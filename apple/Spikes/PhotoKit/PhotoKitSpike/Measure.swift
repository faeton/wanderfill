// What public PhotoKit exposes about each photo in the album `wanderfill-spike`
// (docs/swift-rebuild.md, section 9.3). No private API.
//
// Two outputs:
//   - `detail`, shown on screen only: the values (make, model, lens, filename), for the
//     owner to tell the rows apart. Never committed, never logged.
//   - `row`, the committable line: property names, kinds and yes/no answers only. No
//     value from the owner's library, no coordinate, no date.
import Foundation
import ImageIO
import Photos

struct Measured: Identifiable, Sendable {
    let id: Int
    let detail: String
    let row: String
}

enum Measure {
    static let albumTitle = "wanderfill-spike"

    static func authorize() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// The album's assets: a regular album and a shared (iCloud) album of that name.
    static func assets() -> [(PHAsset, String)] {
        var out: [(PHAsset, String)] = []
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any,
                                                             options: nil)
        albums.enumerateObjects { c, _, _ in
            guard c.localizedTitle == albumTitle else { return }
            let kind = c.assetCollectionSubtype == .albumCloudShared ? "shared album" : "album"
            PHAsset.fetchAssets(in: c, options: nil).enumerateObjects { a, _, _ in
                out.append((a, kind))
            }
        }
        return out
    }

    static func run() async -> [Measured] {
        var rows: [Measured] = []
        for (i, (asset, container)) in assets().enumerated() {
            rows.append(await measure(i + 1, asset, container))
        }
        return rows
    }

    static func measure(_ n: Int, _ asset: PHAsset, _ container: String) async -> Measured {
        let source = sourceName(asset.sourceType)
        let subtypes = subtypeNames(asset.mediaSubtypes)
        let resources = PHAssetResource.assetResources(for: asset)
        let resTypes = resources.map { resourceName($0.type) }.joined(separator: ",")
        let fileShapes = resources.map { shape($0.originalFilename) }.joined(separator: ",")
        let names = resources.map(\.originalFilename).joined(separator: ",")

        // First without the network: does the original exist on this device?
        let local = await imageData(asset, network: false)
        var fetched = local
        var downloaded = false
        var seconds = 0.0
        if local.data == nil {
            let t = Date()
            fetched = await imageData(asset, network: true)
            seconds = Date().timeIntervalSince(t)
            downloaded = fetched.data != nil
        }
        let exif = fetched.data.map(exifOf) ?? Exif()
        let cloud = cloudRoundTrip(asset)

        func yn(_ b: Bool) -> String { b ? "yes" : "no" }
        func has(_ s: String?) -> String { s == nil ? "absent" : "present" }

        let row = [
            "\(n)", container, source, subtypes.isEmpty ? "—" : subtypes, resTypes, fileShapes,
            has(exif.make), has(exif.model), has(exif.lens), has(exif.offset), has(exif.software),
            exif.gps ? "present" : "absent",
            local.data != nil ? "local" : (downloaded ? "downloaded" : "unavailable"),
            downloaded ? String(format: "%.1f s, %@", seconds, sizeBucket(fetched.data!.count))
                       : (local.data.map { sizeBucket($0.count) } ?? "—"),
            yn(fetched.degraded), yn(local.inCloud), cloud,
        ].joined(separator: " | ")

        let detail = """
            #\(n) \(container), \(source), \(subtypes)
            files: \(names)
            make: \(exif.make ?? "—")  model: \(exif.model ?? "—")
            lens: \(exif.lens ?? "—")
            software: \(exif.software ?? "—")  offset: \(exif.offset == nil ? "—" : "present")  GPS: \(exif.gps ? "present" : "absent")
            original: \(local.data != nil ? "on device" : (downloaded ? String(format: "downloaded in %.1f s", seconds) : "could not be read"))
            """
        return Measured(id: n, detail: detail, row: "| \(row) |")
    }

    static let header = """
        | # | container | sourceType | mediaSubtypes | resource types | filename shape | Make | Model | LensModel | OffsetTimeOriginal | Software | GPS | original | fetch | degraded | in iCloud flag | PHCloudIdentifier |
        |---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
        """

    // MARK: - reading

    struct Fetched: Sendable {
        var data: Data?
        var degraded = false
        var inCloud = false
    }

    static func imageData(_ asset: PHAsset, network: Bool) async -> Fetched {
        let o = PHImageRequestOptions()
        o.version = .original
        o.deliveryMode = .highQualityFormat
        o.isNetworkAccessAllowed = network
        o.isSynchronous = false
        return await withCheckedContinuation { cont in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: o) {
                data, _, _, info in
                cont.resume(returning: Fetched(
                    data: data,
                    degraded: (info?[PHImageResultIsDegradedKey] as? Bool) ?? false,
                    inCloud: (info?[PHImageResultIsInCloudKey] as? Bool) ?? false))
            }
        }
    }

    struct Exif: Sendable {
        var make: String?, model: String?, lens: String?, offset: String?, software: String?
        var gps = false
    }

    static func exifOf(_ data: Data) -> Exif {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        else { return Exif() }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        return Exif(make: tiff[kCGImagePropertyTIFFMake] as? String,
                    model: tiff[kCGImagePropertyTIFFModel] as? String,
                    lens: exif[kCGImagePropertyExifLensModel] as? String,
                    offset: exif[kCGImagePropertyExifOffsetTimeOriginal] as? String,
                    software: tiff[kCGImagePropertyTIFFSoftware] as? String,
                    gps: p[kCGImagePropertyGPSDictionary] != nil)
    }

    static func cloudRoundTrip(_ asset: PHAsset) -> String {
        let lib = PHPhotoLibrary.shared()
        let there = lib.cloudIdentifierMappings(forLocalIdentifiers: [asset.localIdentifier])
        guard case .success(let cloud)? = there[asset.localIdentifier] else { return "no mapping" }
        let back = lib.localIdentifierMappings(for: [cloud])
        guard case .success(let local)? = back[cloud] else { return "one way only" }
        return local == asset.localIdentifier ? "both ways" : "maps back elsewhere"
    }

    // MARK: - names

    static func sourceName(_ s: PHAssetSourceType) -> String {
        var n: [String] = []
        if s.contains(.typeUserLibrary) { n.append("userLibrary") }
        if s.contains(.typeCloudShared) { n.append("cloudShared") }
        if s.contains(.typeiTunesSynced) { n.append("iTunesSynced") }
        return n.isEmpty ? "raw \(s.rawValue)" : n.joined(separator: "+")
    }

    static func subtypeNames(_ m: PHAssetMediaSubtype) -> String {
        let all: [(PHAssetMediaSubtype, String)] = [
            (.photoPanorama, "panorama"), (.photoHDR, "HDR"), (.photoScreenshot, "screenshot"),
            (.photoLive, "live"), (.photoDepthEffect, "depthEffect"),
            (.spatialMedia, "spatial"), (.videoStreamed, "streamed"),
            (.videoHighFrameRate, "highFrameRate"), (.videoTimelapse, "timelapse"),
            (.videoCinematic, "cinematic"),
        ]
        let named = all.filter { m.contains($0.0) }
        let known = named.reduce(UInt(0)) { $0 | $1.0.rawValue }
        var out = named.map(\.1)
        if m.rawValue & ~known != 0 { out.append("raw 0x\(String(m.rawValue & ~known, radix: 16))") }
        return out.joined(separator: ",")
    }

    static func resourceName(_ t: PHAssetResourceType) -> String {
        switch t {
        case .photo: "photo"
        case .video: "video"
        case .audio: "audio"
        case .alternatePhoto: "alternatePhoto"
        case .fullSizePhoto: "fullSizePhoto"
        case .fullSizeVideo: "fullSizeVideo"
        case .adjustmentData: "adjustmentData"
        case .adjustmentBasePhoto: "adjustmentBasePhoto"
        case .pairedVideo: "pairedVideo"
        case .fullSizePairedVideo: "fullSizePairedVideo"
        case .adjustmentBasePairedVideo: "adjustmentBasePairedVideo"
        case .adjustmentBaseVideo: "adjustmentBaseVideo"
        case .photoProxy: "photoProxy"
        @unknown default: "raw \(t.rawValue)"
        }
    }

    /// A filename's shape with letters and digits generalised: `IMG_1234.HEIC` is
    /// `AAA_9999.HEIC`. The extension stays; it is a kind, not a value.
    static func shape(_ name: String) -> String {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        let ext = parts.count > 1 ? "." + parts.last! : ""
        let stem = parts.count > 1 ? parts.dropLast().joined(separator: ".") : name
        let s = String(stem.map { $0.isNumber ? "9" : ($0.isLetter ? "A" : $0) })
        // Runs collapsed, so a UUID and a long name do not leak their length either.
        var out = ""
        for ch in s where out.last != ch || !(ch == "9" || ch == "A") { out.append(ch) }
        return out + ext
    }

    static func sizeBucket(_ n: Int) -> String {
        switch n {
        case ..<500_000: "<0.5 MB"
        case ..<2_000_000: "0.5–2 MB"
        case ..<5_000_000: "2–5 MB"
        case ..<15_000_000: "5–15 MB"
        default: ">15 MB"
        }
    }
}

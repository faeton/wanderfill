// Every public signal PhotoKit and the original's metadata give about where a photo came
// from (docs/swift-rebuild.md, section 9.3). No private API.
//
// It reads the album `wanderfill-spike`, and the shared albums (up to 8 photos of each),
// and writes one JSON record per photo to `photokit-<platform>.json` in the output folder
// (launch argument `-out DIR`, else Documents). That file holds values (models, filenames,
// dates) and stays on the owner's machine: it is joined there with the true kind of each
// photo, read from the Mac's database, and only the per-kind counts are committed.
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

enum Measure {
    static let albumTitle = "wanderfill-spike"
    static let sharedPerAlbum = 8

    #if os(iOS)
    static let platform = "ios"
    #else
    static let platform = "mac"
    #endif

    static func authorize() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// (asset, container) for the spike album and a few photos of every shared album.
    static func assets() -> [(PHAsset, String)] {
        var out: [(PHAsset, String)] = []
        let only = PHFetchOptions()
        only.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { c, _, _ in
                guard c.localizedTitle == albumTitle else { return }
                PHAsset.fetchAssets(in: c, options: only).enumerateObjects { a, _, _ in
                    out.append((a, "album"))
                }
            }
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared,
                                                options: nil)
            .enumerateObjects { c, _, _ in
                let opts = PHFetchOptions()
                opts.predicate = only.predicate
                opts.fetchLimit = sharedPerAlbum
                PHAsset.fetchAssets(in: c, options: opts).enumerateObjects { a, _, _ in
                    out.append((a, "shared-album"))
                }
            }
        return out
    }

    static func run(progress: @escaping @MainActor (Int, Int) -> Void) async -> [[String: Any]] {
        let all = assets()
        var rows: [[String: Any]] = []
        for (i, (asset, container)) in all.enumerated() {
            await progress(i, all.count)
            rows.append(await measure(asset, container))
        }
        return rows
    }

    static func measure(_ asset: PHAsset, _ container: String) async -> [String: Any] {
        var r: [String: Any] = [:]
        r["container"] = container
        r["localIdentifier"] = asset.localIdentifier
        r["cloudIdentifier"] = cloudIdentifier(asset)
        r["sourceType"] = asset.sourceType.rawValue
        r["mediaSubtypes"] = asset.mediaSubtypes.rawValue
        r["pixels"] = [asset.pixelWidth, asset.pixelHeight]
        r["burst"] = asset.burstIdentifier != nil
        if #available(iOS 26, macOS 26, *) {
            r["contentType"] = asset.contentType.identifier
            if let added = asset.addedDate, let created = asset.creationDate {
                r["addedMinusCreated_s"] = added.timeIntervalSince(created)
            }
        }
        if let m = asset.modificationDate, let c = asset.creationDate {
            r["modifiedMinusCreated_s"] = m.timeIntervalSince(c)
        }
        if let loc = asset.location {
            r["location"] = true
            r["locationAccuracy_m"] = loc.horizontalAccuracy
            if let c = asset.creationDate { r["locationMinusCreated_s"] = loc.timestamp.timeIntervalSince(c) }
        } else {
            r["location"] = false
        }
        if #available(iOS 27, macOS 27, *) {
            r["extendedOriginalFilename"] = asset.extendedMetadata.originalFilename
        }

        let resources = PHAssetResource.assetResources(for: asset)
        r["resources"] = resources.map { res -> [String: Any] in
            var d: [String: Any] = ["type": res.type.rawValue,
                                    "originalFilename": res.originalFilename]
            if #available(iOS 26, macOS 26, *) { d["contentType"] = res.contentType.identifier }
            return d
        }

        // The original, first without the network, so a download is measured, not assumed.
        let local = await imageData(asset, network: false)
        var fetched = local
        // No download unless `-network YES`: a slow link stalls the run for minutes a photo;
        // a photo whose original is not on the device is then recorded as such.
        let mayDownload = UserDefaults.standard.bool(forKey: "network")
        if local.data == nil && mayDownload {
            let t = Date()
            fetched = await imageData(asset, network: true)
            r["download_s"] = Date().timeIntervalSince(t)
        }
        r["original"] = local.data != nil ? "local" : (fetched.data != nil ? "downloaded" : (mayDownload ? "unavailable" : "not on device, not fetched"))
        r["inCloudFlag"] = local.inCloud
        r["degraded"] = fetched.degraded
        if let data = fetched.data {
            r["bytes"] = data.count
            r["meta"] = metadata(data)
        }
        return r
    }

    // MARK: - the original's metadata

    static func metadata(_ data: Data) -> [String: Any] {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return [:] }
        var m: [String: Any] = [:]
        m["fileType"] = CGImageSourceGetType(src) as String?
        guard let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        else { return m }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any]
        m["make"] = tiff[kCGImagePropertyTIFFMake]
        m["model"] = tiff[kCGImagePropertyTIFFModel]
        m["software"] = tiff[kCGImagePropertyTIFFSoftware]
        m["hostComputer"] = tiff[kCGImagePropertyTIFFHostComputer]
        m["lensMake"] = exif[kCGImagePropertyExifLensMake]
        m["lensModel"] = exif[kCGImagePropertyExifLensModel]
        m["offsetTimeOriginal"] = exif[kCGImagePropertyExifOffsetTimeOriginal]
        m["dateTimeOriginal"] = exif[kCGImagePropertyExifDateTimeOriginal] != nil
        m["subsecTimeOriginal"] = exif[kCGImagePropertyExifSubsecTimeOriginal] != nil
        m["userComment"] = exif[kCGImagePropertyExifUserComment] != nil
        m["exif"] = !exif.isEmpty
        m["gps"] = gps != nil
        m["gpsPositioningError"] = gps?[kCGImagePropertyGPSHPositioningError] != nil
        m["gpsSpeed"] = gps?[kCGImagePropertyGPSSpeed] != nil
        m["makerApple"] = p[kCGImagePropertyMakerAppleDictionary] != nil
        m["iptc"] = p[kCGImagePropertyIPTCDictionary] != nil
        m["profileName"] = p[kCGImagePropertyProfileName]
        if let xmp = CGImageSourceCopyMetadataAtIndex(src, 0, nil) {
            m["xmpCreatorTool"] = CGImageMetadataCopyStringValueWithPath(
                xmp, nil, "xmp:CreatorTool" as CFString) as String?
            var tags: [String] = []
            CGImageMetadataEnumerateTagsUsingBlock(xmp, nil, nil) { path, _ in
                tags.append(path as String)
                return true
            }
            m["xmpTopLevel"] = tags.sorted()
        }
        return m
    }

    // MARK: - reading

    struct Fetched: @unchecked Sendable {
        var data: Data?
        var degraded = false
        var inCloud = false
    }

    static func imageData(_ asset: PHAsset, network: Bool) async -> Fetched {
        let o = PHImageRequestOptions()
        o.version = .original
        o.deliveryMode = .highQualityFormat
        o.isNetworkAccessAllowed = network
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

    static func cloudIdentifier(_ asset: PHAsset) -> String? {
        let lib = PHPhotoLibrary.shared()
        let there = lib.cloudIdentifierMappings(forLocalIdentifiers: [asset.localIdentifier])
        guard case .success(let cloud)? = there[asset.localIdentifier] else { return nil }
        return cloud.stringValue
    }

    static func write(_ rows: [[String: Any]]) throws -> URL {
        let dir: URL
        if let d = UserDefaults.standard.string(forKey: "out") {
            dir = URL(fileURLWithPath: (d as NSString).expandingTildeInPath)
        } else {
            dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        }
        let url = dir.appendingPathComponent("photokit-\(platform).json")
        let data = try JSONSerialization.data(withJSONObject: rows,
                                              options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}

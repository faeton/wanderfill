// `PhotoLibraryReading` with PhotoKit and ImageIO: the only file of the app that touches
// the photo library. Public API only, never a private property (section 9.3). It reads and
// never writes: no change request, no album, no edit. And it never downloads: the original
// is asked for with the network off, so an original that only iCloud has comes back as
// `.notOnDevice`, which costs nothing (on a poor link one download took minutes,
// 2026-12-07).
import Foundation
import ImageIO
import Photos

struct PhotoKitLibrary: PhotoLibraryReading {
    var knowsArrival: Bool {
        if #available(iOS 26, *) { return true }
        return false
    }

    static func access(_ s: PHAuthorizationStatus) -> PhotoAccess {
        switch s {
        case .authorized: .full
        case .limited: .limited
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    /// Read access is `.readWrite` in PhotoKit's words; `.addOnly` cannot read. Nothing in
    /// this app writes.
    func access() -> PhotoAccess { Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    func requestAccess() async -> PhotoAccess {
        Self.access(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    func assets(createdFrom from: Date?, before: Date?,
                wantsName: @Sendable (LibraryAsset) -> Bool,
                progress: @Sendable (Int, Int) -> Void) async throws -> [LibraryAsset] {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        var parts = [NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                 PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)]
        if let from { parts.append(NSPredicate(format: "creationDate >= %@", from as NSDate)) }
        if let before { parts.append(NSPredicate(format: "creationDate < %@", before as NSDate)) }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: parts)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        let total = result.count
        var out: [LibraryAsset] = []
        out.reserveCapacity(total)
        progress(0, total)
        for i in 0..<total {
            if i % 200 == 0 {
                try Task.checkCancellation()
                if i > 0 { progress(i, total) }
            }
            let a = result.object(at: i)
            var asset = Self.asset(a)
            if wantsName(asset) { asset.originalName = Self.originalName(a) }
            out.append(asset)
        }
        try Task.checkCancellation()
        progress(total, total)
        return out
    }

    static func asset(_ a: PHAsset) -> LibraryAsset {
        let kind: LibraryAsset.Kind = switch a.mediaType {
        case .image: .photo
        case .video: .video
        default: .other
        }
        let shelf: LibraryAsset.Shelf = a.sourceType == .typeUserLibrary ? .userLibrary
            : a.sourceType.contains(.typeCloudShared) ? .sharedAlbum : .other
        var added: Date?
        if #available(iOS 26, *) { added = a.addedDate }
        let c = a.location?.coordinate
        let valid = c.map { CLLocationCoordinate2DIsValid($0) } ?? false
        return LibraryAsset(id: a.localIdentifier, kind: kind, shelf: shelf,
                            created: a.creationDate, added: added,
                            latitude: valid ? c?.latitude : nil, longitude: valid ? c?.longitude : nil,
                            screenshot: a.mediaSubtypes.contains(.photoScreenshot),
                            favorite: a.isFavorite, originalName: nil)
    }

    /// The photo resource's `originalFilename`: the measured value, equal to the Mac
    /// database's `ZORIGINALFILENAME` (100 of 100). Reading the resource list downloads
    /// nothing.
    static func originalName(_ a: PHAsset) -> String? {
        let resources = PHAssetResource.assetResources(for: a)
        return (resources.first { $0.type == .photo } ?? resources.first { $0.type == .fullSizePhoto })?
            .originalFilename
    }

    /// The options every request for an original uses: the network is off.
    static func originalOptions() -> PHImageRequestOptions {
        let o = PHImageRequestOptions()
        o.version = .original
        o.deliveryMode = .highQualityFormat
        o.isNetworkAccessAllowed = false
        o.isSynchronous = false
        return o
    }

    func localOriginals(of ids: [String]) async throws -> [String: OriginalRead] {
        var out: [String: OriginalRead] = [:]
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        result.enumerateObjects { a, _, _ in assets.append(a) }
        for a in assets {
            try Task.checkCancellation()
            out[a.localIdentifier] = await Self.original(a)
        }
        // An id PhotoKit no longer has was not read.
        for id in ids where out[id] == nil { out[id] = .unreadable }
        return out
    }

    private struct Answer: @unchecked Sendable {
        let data: Data?
        let info: [AnyHashable: Any]?
    }

    static func original(_ a: PHAsset) async -> OriginalRead {
        let answer: Answer = await withCheckedContinuation { cont in
            PHImageManager.default().requestImageDataAndOrientation(
                for: a, options: originalOptions()) { data, _, _, info in
                cont.resume(returning: Answer(data: data, info: info))
            }
        }
        return read(answer.data, info: answer.info)
    }

    /// What one answer means. A degraded image is never read as the original.
    static func read(_ data: Data?, info: [AnyHashable: Any]?) -> OriginalRead {
        if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return .degraded }
        guard let data else {
            return (info?[PHImageResultIsInCloudKey] as? Bool) == true ? .notOnDevice : .unreadable
        }
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, opts),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, opts) as? [String: Any]
        else { return .unreadable }
        return .read(OriginalMetadata(properties: props))
    }
}

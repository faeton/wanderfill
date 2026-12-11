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

    func observeChanges(_ onChange: @escaping @Sendable () -> Void) -> AnyObject {
        ChangeObserver(onChange)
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

    static func original(_ a: PHAsset) async -> OriginalRead {
        let manager = PHImageManager.default()
        return await OriginalRequest.run(
            start: { handler in
                manager.requestImageDataAndOrientation(for: a, options: originalOptions()) {
                    data, _, _, info in handler(data, info)
                }
            },
            cancel: { manager.cancelImageRequest($0) })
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

/// PhotoKit's change notices for as long as it lives. `photoLibraryDidChange` comes "on an
/// arbitrary serial queue" (PHPhotoLibrary.h); the picker header says a change of a limited
/// selection made in the system's picker is reported here too.
final class ChangeObserver: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let onChange: @Sendable () -> Void

    init(_ onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }

    func photoLibraryDidChange(_ changeInstance: PHChange) { onChange() }
}

/// One request for an original, answered exactly once.
///
/// The header promises the handler of `requestImageDataAndOrientation` is "called exactly
/// once". This does not lean on that: a continuation resumed twice traps the process, so
/// - the first final answer resumes, and every later call is ignored;
/// - a degraded answer does not resume at once, as a final one may follow; if none comes
///   within `grace`, the request is cancelled and the answer is `.degraded`;
/// - a request with no answer within `limit` is cancelled and is `.unreadable`;
/// - a cancelled task cancels the request and is `.unreadable` (the caller then stops at
///   its next cancellation check).
final class OriginalRequest: @unchecked Sendable {
    typealias Handler = @Sendable (Data?, [AnyHashable: Any]?) -> Void

    private let lock = NSLock()
    private var continuation: CheckedContinuation<OriginalRead, Never>?
    private var finished = false
    /// The answer given before the continuation was there (a cancellation that came first).
    private var pending: OriginalRead?
    private var sawDegraded = false
    private var id: PHImageRequestID?
    private var cancelRequest: (@Sendable (PHImageRequestID) -> Void)?

    static func run(start: @escaping @Sendable (@escaping Handler) -> PHImageRequestID,
                    cancel: @escaping @Sendable (PHImageRequestID) -> Void,
                    grace: Duration = .seconds(5), limit: Duration = .seconds(30)) async -> OriginalRead {
        let r = OriginalRequest()
        r.cancelRequest = cancel
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<OriginalRead, Never>) in
                let early = r.lock.withLock { () -> OriginalRead? in
                    if r.finished { return r.pending }
                    r.continuation = c
                    return nil
                }
                if let early { c.resume(returning: early); return }
                if Task.isCancelled { r.finish(.unreadable, cancelling: true); return }
                let id = start { data, info in r.answer(data, info, grace: grace) }
                let stop = r.lock.withLock { () -> Bool in
                    r.id = id
                    return r.finished
                }
                // Answered synchronously, or cancelled meanwhile: nothing more to wait for.
                if stop { return }
                Task {
                    try? await Task.sleep(for: limit)
                    r.finish(r.lock.withLock { r.sawDegraded } ? .degraded : .unreadable, cancelling: true)
                }
            }
        } onCancel: {
            r.finish(.unreadable, cancelling: true)
        }
    }

    private func answer(_ data: Data?, _ info: [AnyHashable: Any]?, grace: Duration) {
        if (info?[PHImageResultIsDegradedKey] as? Bool) == true {
            let first = lock.withLock { () -> Bool in
                defer { sawDegraded = true }
                return !sawDegraded && !finished
            }
            guard first else { return }
            Task {
                try? await Task.sleep(for: grace)
                self.finish(.degraded, cancelling: true)
            }
            return
        }
        finish(PhotoKitLibrary.read(data, info: info), cancelling: false)
    }

    /// Resumes once; every later call does nothing.
    func finish(_ value: OriginalRead, cancelling: Bool) {
        let (c, id) = lock.withLock { () -> (CheckedContinuation<OriginalRead, Never>?, PHImageRequestID?) in
            guard !finished else { return (nil, nil) }
            finished = true
            if continuation == nil { pending = value }
            defer { continuation = nil }
            return (continuation, id)
        }
        guard let c else { return }
        if cancelling, let id { cancelRequest?(id) }
        c.resume(returning: value)
    }
}

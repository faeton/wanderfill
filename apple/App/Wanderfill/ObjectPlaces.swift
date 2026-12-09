// Every series object's place, for the groups below z9, made on the device (the owner,
// 2026-12-09): the app does not hand NomadMania's catalogue out, it reads NomadMania's own
// public map tiles when the owner asks, as the map reads them anyway.
//
// The `series2` layer shows every object at z6 (measured 2026-12-09, swift/Sources/
// WanderGeo/Series/SeriesHarvest.swift and docs/nomadmania-api.md), so the 4,096 z6 tiles
// are enough: about 1,070 of them have objects, some 14 MB in all, and each place is good
// to about a hundred metres, finer than a group below z9 needs. A tile that did not arrive
// makes the download incomplete, and nothing is replaced (R8): it is asked for again, the
// tiles that did arrive come from the cache.
//
// A build may still carry `series-objects.bin` (the owner's own builds); the download
// takes its place, and a build given to others is to carry none (docs/catalogue-service.md).
import Foundation
import WanderGeo

@MainActor
@Observable
final class ObjectPlaces {
    enum State: Equatable {
        case none
        /// A file there, with its day and size.
        case have(made: String, objects: Int, bundled: Bool)
        case downloading(done: Int, of: Int)
        case failed(String)
    }

    private(set) var state: State = .none
    /// Bumped when a new file is in place, so that the map regroups.
    private(set) var version = 0
    /// The owner said "not now" to the offer, for this launch.
    var offerDismissed = false

    nonisolated static let downloaded: URL? = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("series-objects.bin")

    /// The downloaded file, else the bundled one, else nothing.
    nonisolated static func currentURL() -> (url: URL, bundled: Bool)? {
        if let d = downloaded, FileManager.default.fileExists(atPath: d.path) { return (d, false) }
        if let b = Bundle.main.url(forResource: "series-objects", withExtension: "bin") {
            return (b, true)
        }
        return nil
    }

    func refresh() {
        Task {
            let found = await Task.detached(priority: .utility) { () -> State in
                guard let (url, bundled) = Self.currentURL(),
                      let data = try? Data(contentsOf: url),
                      let file = try? SeriesObjects(decoding: [UInt8](data)) else { return .none }
                return .have(made: file.made, objects: file.objects.count, bundled: bundled)
            }.value
            if case .downloading = state { return }
            state = found
        }
    }

    func download() {
        if case .downloading = state { return }
        state = .downloading(done: 0, of: 4096)
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<SeriesObjects, Failure> in
                guard let caches = FileManager.default.urls(for: .cachesDirectory,
                                                            in: .userDomainMask).first else {
                    return .failure(Failure("no cache directory"))
                }
                let day = Self.today()
                let dir = caches.appendingPathComponent("series-harvest/\(day)").path
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                let reader = TileReader(cacheDirectory: dir)
                do {
                    let harvest = try await SeriesHarvest.run(
                        reader: reader, guideZoom: 6, zoom: 6, jobs: 6,
                        progress: { _, done, total in
                            Task { @MainActor in ObjectPlaces.shared?.progress(done, total) }
                        })
                    guard harvest.failed.isEmpty else {
                        return .failure(Failure("\(harvest.failed.count) map tiles did not arrive"))
                    }
                    let file = try SeriesObjects(made: day, zoom: 6, tilesRead: harvest.tilesRead,
                                                 objects: harvest.objects)
                    guard let url = Self.downloaded else { return .failure(Failure("no place to keep it")) }
                    try Data(file.encoded()).write(to: url, options: .atomic)
                    return .success(file)
                } catch let error as GeoError {
                    return .failure(Failure("\(error)"))
                } catch {
                    return .failure(Failure("it could not be written"))
                }
            }.value
            switch result {
            case .success(let file):
                state = .have(made: file.made, objects: file.objects.count, bundled: false)
                version += 1
                ObjectGroups.forget()
            case .failure(let f):
                state = .failed(f.why)
            }
        }
    }

    private func progress(_ done: Int, _ total: Int) {
        if case .downloading = state { state = .downloading(done: done, of: total) }
    }

    struct Failure: Error { let why: String; init(_ why: String) { self.why = why } }

    nonisolated static func today() -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: .now)
    }

    /// The one the app uses, for the harvest's progress.
    static weak var shared: ObjectPlaces?
}

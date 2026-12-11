// The state of the photo layer, in the model so a fold keeps it (section 11.7): whether it
// is on, whether its card is open, the access PhotoKit gives, and the last reading.
//
// Access is asked only when the owner turns the layer on, never at launch. The reading runs
// off the main thread, says how far it got, and can be cancelled; a cancelled reading
// leaves the dots of the last finished one, or none, never part of a library drawn as if
// it were all of it.
import Foundation
import Observation
import WanderModel
import WanderReview

/// What the status view shows of one finished reading.
struct PhotoLibrarySummary: Sendable, Equatable {
    let access: PhotoAccess
    let knowsArrival: Bool
    let read: Int
    let counted: Int
    let located: Int
    let established: Int
    let unknown: Int
    let span: ClosedRange<Day>?
    let leftOut: PhotoKitScan.LeftOut
    let finishedAt: Date

    init(_ s: PhotoKitScan, at: Date = .now) {
        access = s.access
        knowsArrival = s.knowsArrival
        read = s.read
        counted = s.located.count + s.withoutLocation.count
        located = s.located.count
        let o = s.origins
        established = Origin.established.reduce(0) { $0 + (o[$1] ?? 0) }
        unknown = o[.unknown] ?? 0
        span = s.span
        leftOut = s.leftOut
        finishedAt = at
    }
}

@MainActor
@Observable
final class PhotoLayerModel {
    enum Reading: Equatable, Sendable {
        case idle
        case reading(done: Int, of: Int)
        case cancelled
        case failed(String)
        case done
    }

    /// The owner's switch. The dots are drawn only while it is on.
    private(set) var shown = false
    var cardShown = false
    private(set) var access: PhotoAccess
    private(set) var reading: Reading = .idle
    private(set) var summary: PhotoLibrarySummary?
    private(set) var dots: PhotoDots?

    /// What the map draws: nil while the layer is off.
    var mapDots: PhotoDots? { shown ? dots : nil }

    @ObservationIgnored let library: any PhotoLibraryReading
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var version = 0

    init(library: any PhotoLibraryReading = PhotoKitLibrary()) {
        self.library = library
        access = library.access()
    }

    var isReading: Bool { if case .reading = reading { true } else { false } }

    /// The owner pressed the switch. Turning it on asks for access if it was never asked,
    /// and reads the library if there is no reading yet.
    func setShown(_ on: Bool) async {
        guard on else { shown = false; return }
        access = library.access()
        if access == .notDetermined { access = await library.requestAccess() }
        guard access.mayRead else { shown = false; cardShown = true; return }
        shown = true
        if dots == nil && !isReading { read() }
    }

    /// Reads the access again, for a return from Settings. It may have been taken away.
    func refreshAccess() {
        let now = library.access()
        guard now != access else { return }
        access = now
        if !now.mayRead {
            cancel()
            shown = false
            dots = nil
            summary = nil
            reading = .idle
        }
    }

    func read() {
        task?.cancel()
        guard access.mayRead else { return }
        version += 1
        let version = self.version
        let source = PhotoKitSource(library: library)
        reading = .reading(done: 0, of: 0)
        let progress: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.version == version, self.isReading else { return }
                self.reading = .reading(done: done, of: total)
            }
        }
        task = Task { [weak self] in
            do {
                // Off the main thread; cancelling this task cancels that one.
                let work = Task.detached(priority: .userInitiated) {
                    let scan = try await source.scan(progress: progress)
                    try Task.checkCancellation()
                    return (scan, PhotoDots.build(scan.located, version: version))
                }
                let result = try await withTaskCancellationHandler {
                    try await work.value
                } onCancel: {
                    work.cancel()
                }
                guard let self, self.version == version, !Task.isCancelled else { return }
                self.summary = PhotoLibrarySummary(result.0)
                self.dots = result.1
                self.reading = .done
            } catch {
                guard let self, self.version == version else { return }
                if error is CancellationError || Task.isCancelled {
                    self.reading = .cancelled
                } else if let e = error as? PhotoSourceError {
                    self.access = self.library.access()
                    self.reading = .failed(e.message)
                } else {
                    self.reading = .failed("the library could not be read")
                }
            }
        }
    }

    func cancel() {
        guard isReading else { return }
        task?.cancel()
        task = nil
        reading = .cancelled
    }
}

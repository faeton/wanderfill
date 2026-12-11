// The photos on this phone as a `PhotoSource` (docs/swift-rebuild.md, sections 9.1 to 9.3).
//
// Why here, in the app, and not in the package: R3 keeps every Apple framework out of the
// core, and section 4.1 puts the PhotoKit adapter under `apple/`. The policy below imports
// no Apple framework either: it reads PhotoKit through `PhotoLibraryReading`, which
// `PhotoKitLibrary.swift` implements with PhotoKit and ImageIO, and which the unit tests
// implement with made-up assets.
//
// What a photo's origin is, as section 9.3 decided after the measurements of 2026-12-07
// and 12-08 (the model declaration of its first draft is dropped):
// - `addedWhenTaken` (the doc's "ownModel" on the phone): a photo, not a video, in the
//   user's own library, not a screenshot, added within 60 s of its creation date (0 s
//   included, 60 s not), whose original file name is the camera's `IMG_` and four digits
//   with a HEIC, JPG, JPEG or DNG extension. Exactly the rule scored over the owner's
//   library (`apple/Spikes/PhotoKit/score_library.py`). None of it needs the original.
// - everything else is `unknown`: never the owner's by default (R8).
//
// The clock, separately: `OffsetTimeOriginal` from the original's EXIF, read only when the
// original is already on the phone (never a download), only for `addedWhenTaken` photos,
// and only when the caller asks (`ClockReading.localOriginals`). A photo without it has no
// clock (`PhotoAsset.zone == nil`), is dated by UTC, and supports no plan
// (`PhotoKitPolicy.supportsPlan`). No zone is estimated from the coordinate here: there is
// no bundled boundary file yet, and `TimeZone.current` is never a photo's clock.
import Foundation
import WanderModel
import WanderReview

/// What this app may read of the library, as PhotoKit says it.
enum PhotoAccess: String, Sendable, Equatable {
    /// Not asked yet. Asked only when the owner turns on something that needs it.
    case notDetermined
    case denied
    /// Screen Time or a device profile forbids it; the owner may not be able to change it.
    case restricted
    /// Only the photos the owner selected: the rest of the library is a hole, not absence.
    case limited
    case full

    var mayRead: Bool { self == .limited || self == .full }
}

/// What PhotoKit says of one asset without downloading anything (section 9.3, "what public
/// PhotoKit gives without downloading anything").
struct LibraryAsset: Sendable, Hashable {
    enum Kind: Sendable, Hashable { case photo, video, other }
    /// `sourceType`: the user's library, a shared album (`cloudShared`), or anything else.
    enum Shelf: Sendable, Hashable { case userLibrary, sharedAlbum, other }

    /// The `localIdentifier`.
    let id: String
    let kind: Kind
    let shelf: Shelf
    /// `creationDate`, an absolute instant.
    let created: Date?
    /// `addedDate` (iOS 26 and later); nil before, which makes every photo `unknown`.
    let added: Date?
    let latitude: Double?
    let longitude: Double?
    let screenshot: Bool
    let favorite: Bool
    /// `PHAssetResource.originalFilename` of the photo resource. The adapter reads it only
    /// for an asset the policy asks about (`PhotoKitPolicy.needsName`): nil otherwise.
    var originalName: String?
}

/// The few EXIF and TIFF values the policy reads from an original.
struct OriginalMetadata: Sendable, Hashable {
    var make: String?
    var model: String?
    var lens: String?
    var software: String?
    var offsetTimeOriginal: String?
    var dateTimeOriginal: String?

    /// From ImageIO's properties of the first image (`CGImageSourceCopyPropertiesAtIndex`),
    /// by the keys' string values, so a test can hand in a made-up dictionary.
    init(properties p: [String: Any]) {
        let tiff = p["{TIFF}"] as? [String: Any] ?? [:]
        let exif = p["{Exif}"] as? [String: Any] ?? [:]
        func s(_ d: [String: Any], _ k: String) -> String? {
            guard let v = d[k] as? String else { return nil }
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            return t.isEmpty ? nil : t
        }
        make = s(tiff, "Make")
        model = s(tiff, "Model")
        software = s(tiff, "Software")
        lens = s(exif, "LensModel")
        offsetTimeOriginal = s(exif, "OffsetTimeOriginal")
        dateTimeOriginal = s(exif, "DateTimeOriginal")
    }

    init(make: String? = nil, model: String? = nil, lens: String? = nil, software: String? = nil,
         offsetTimeOriginal: String? = nil, dateTimeOriginal: String? = nil) {
        self.make = make
        self.model = model
        self.lens = lens
        self.software = software
        self.offsetTimeOriginal = offsetTimeOriginal
        self.dateTimeOriginal = dateTimeOriginal
    }
}

/// What came back when the original was asked for with the network off.
enum OriginalRead: Sendable, Hashable {
    case read(OriginalMetadata)
    /// Only iCloud has the original. It was not fetched, and is not fetched here, ever.
    case notOnDevice
    /// A degraded image came back (`PHImageResultIsDegradedKey`): its metadata is not the
    /// original's, so nothing of it is used.
    case degraded
    /// It came back and ImageIO could not read it.
    case unreadable
}

/// The PhotoKit calls the source needs, behind a protocol so the policy can be tested
/// without a library. Nothing here writes, and nothing here may reach the network: there
/// is no parameter that would allow a download.
protocol PhotoLibraryReading: Sendable {
    /// Whether `addedDate` exists on this system (iOS 26 and later). Without it no photo
    /// can be told apart, and the source says so (`OriginResolution.none`).
    var knowsArrival: Bool { get }
    func access() -> PhotoAccess
    /// Asks the owner. Call only from something the owner pressed.
    func requestAccess() async -> PhotoAccess
    /// Every photo and video created in `[from, before)` (nil: open), oldest first.
    /// `wantsName` says for which the original file name is to be read. `progress` is
    /// told (done, total) as it goes. Throws `CancellationError` when cancelled, and never
    /// returns part of the library as if it were all of it.
    func assets(createdFrom from: Date?, before: Date?,
                wantsName: @Sendable (LibraryAsset) -> Bool,
                progress: @Sendable (Int, Int) -> Void) async throws -> [LibraryAsset]
    /// The metadata of the originals already on this device, by `localIdentifier`. One
    /// that only iCloud has is `.notOnDevice`: never downloaded.
    func localOriginals(of ids: [String]) async throws -> [String: OriginalRead]
    /// Calls `onChange`, on any queue, whenever PhotoKit reports a change of the library,
    /// a change of a limited selection made in the system's picker included. Holds on for
    /// as long as the returned object lives.
    func observeChanges(_ onChange: @escaping @Sendable () -> Void) -> AnyObject
}

// -- the policy --------------------------------------------------------------------------------

/// Section 9.3's rules, as functions of what PhotoKit said. Stricter where the document
/// leaves room: a photo is `unknown` unless shown otherwise.
enum PhotoKitPolicy {
    /// Added at most this long after it was taken; 60 s itself is not within (the scoring
    /// script's `0 <= d < 60`).
    static let addedWithin: TimeInterval = 60

    /// The extensions the camera's names were scored with.
    static let cameraExtensions: Set<String> = ["HEIC", "heic", "JPG", "jpg", "JPEG", "jpeg", "DNG"]

    /// `IMG_` and exactly four digits, a dot, one of `cameraExtensions`.
    static func isCameraName(_ name: String?) -> Bool {
        guard let name, name.hasPrefix("IMG_") else { return false }
        let rest = name.dropFirst(4)
        guard let dot = rest.firstIndex(of: ".") else { return false }
        let digits = rest[..<dot], ext = rest[rest.index(after: dot)...]
        return digits.count == 4 && digits.allSatisfy { ("0"..."9").contains($0) }
            && cameraExtensions.contains(String(ext))
    }

    /// Everything but the name: a photo of the user's library, not a screenshot, added
    /// within the minute. Only these have their file name read.
    static func needsName(_ a: LibraryAsset) -> Bool {
        guard a.kind == .photo, a.shelf == .userLibrary, !a.screenshot,
              let created = a.created, let added = a.added else { return false }
        let d = added.timeIntervalSince(created)
        return d >= 0 && d < addedWithin
    }

    static func origin(_ a: LibraryAsset) -> Origin {
        needsName(a) && isCameraName(a.originalName) ? .addedWhenTaken : .unknown
    }

    /// `+HH:MM` or `-HH:MM` as seconds east of UTC; nil for anything else, or a zone no
    /// place has.
    static func offsetSeconds(_ s: String?) -> Int? {
        guard let s, s.count == 6 else { return nil }
        let c = Array(s)
        guard c[0] == "+" || c[0] == "-", c[3] == ":",
              let h = Int(String(c[1...2])), let m = Int(String(c[4...5])), m < 60
        else { return nil }
        let v = (h * 3600 + m * 60) * (c[0] == "-" ? -1 : 1)
        return v >= -12 * 3600 && v <= 14 * 3600 ? v : nil
    }

    /// EXIF `YYYY:MM:DD HH:MM:SS` as seconds since 1970 on its own wall clock.
    static func wallSeconds(_ s: String?) -> Int64? {
        guard let s, s.count >= 19 else { return nil }
        let c = Array(s)
        func n(_ r: ClosedRange<Int>) -> Int? { Int(String(c[r])) }
        guard c[4] == ":", c[7] == ":", c[10] == " ", c[13] == ":", c[16] == ":",
              let y = n(0...3), let mo = n(5...6), let d = n(8...9),
              let h = n(11...12), let mi = n(14...15), let se = n(17...18),
              (1...12).contains(mo), (1...31).contains(d), h < 24, mi < 60, se < 61
        else { return nil }
        return Int64(Day(y, mo, d).daysSince1970) * 86_400 + Int64(h * 3600 + mi * 60 + se)
    }

    /// Why a photo has the clock it has.
    enum ClockSource: Sendable, Hashable {
        /// `OffsetTimeOriginal`, with `DateTimeOriginal` naming the same instant as
        /// PhotoKit's creation date.
        case recorded(Int)
        /// The original was read and has no usable offset, or its own time disagrees with
        /// the creation date (edited in Photos, or not the camera's).
        case notRecorded
        /// The original is only in iCloud: not read.
        case notOnDevice
        case degraded
        case unreadable
        /// Not asked: the caller did not want clocks, or the photo is not `addedWhenTaken`.
        case notAsked

        var zone: Int? { if case .recorded(let z) = self { z } else { nil } }
    }

    /// The clock of a photo created at `created`, from what its original said.
    static func clock(created: Date, read: OriginalRead?) -> ClockSource {
        guard let read else { return .notAsked }
        switch read {
        case .notOnDevice: return .notOnDevice
        case .degraded: return .degraded
        case .unreadable: return .unreadable
        case .read(let m):
            guard let zone = offsetSeconds(m.offsetTimeOriginal),
                  let wall = wallSeconds(m.dateTimeOriginal) else { return .notRecorded }
            // The original's own time, through its own offset, has to be PhotoKit's
            // creation date: EXIF keeps whole seconds, the creation date keeps fractions.
            let utc = Double(wall - Int64(zone))
            let gap = created.timeIntervalSince1970 - utc
            return gap > -1 && gap < 1.5 ? .recorded(zone) : .notRecorded
        }
    }

    /// R12 on the phone: a plan may rest on this photo. `addedWhenTaken`, a clock read from
    /// its own original, and that clock one that can be the local one where it is.
    static func supportsPlan(_ p: PhotoAsset) -> Bool {
        p.origin == .addedWhenTaken && p.clock == .recorded && p.clockFits
    }

    /// The UUID at the front of a `localIdentifier` (`PhotoAsset.id`).
    static func uuid(_ localIdentifier: String) -> String {
        String(localIdentifier.split(separator: "/", maxSplits: 1).first ?? Substring(localIdentifier))
    }
}

// -- one reading of the library -----------------------------------------------------------------

/// Everything one pass over the library found: the photos and what was left out and why.
struct PhotoKitScan: Sendable, Equatable {
    struct LeftOut: Sendable, Equatable {
        var screenshots = 0
        var sharedAlbums = 0
        /// No creation date: not dated, so in no window.
        var undated = 0
        /// Neither a photo nor a video.
        var otherKinds = 0
    }

    struct Clocks: Sendable, Equatable {
        var recorded = 0
        var notRecorded = 0
        var notOnDevice = 0
        var degraded = 0
        var unreadable = 0
    }

    let access: PhotoAccess
    let knowsArrival: Bool
    /// Assets PhotoKit returned for the window, before anything was left out.
    let read: Int
    /// With a place: by `taken`, then id.
    let located: [PhotoAsset]
    let withoutLocation: [DatedPhoto]
    let leftOut: LeftOut
    /// Of the photos whose clock was asked for.
    let clocks: Clocks

    var origins: [Origin: Int] {
        var out: [Origin: Int] = [:]
        for p in located { out[p.origin, default: 0] += 1 }
        for p in withoutLocation { out[p.origin, default: 0] += 1 }
        return out
    }

    /// First and last day of the photos counted, on their own clocks (UTC where none).
    var span: ClosedRange<Day>? {
        let days = located.map(\.date) + withoutLocation.map(\.date)
        guard let lo = days.min(), let hi = days.max() else { return nil }
        return lo...hi
    }

    var coverage: Coverage {
        Coverage(spans: span.map { [$0] } ?? [], holes: access == .limited ? .limitedAccess : .none)
    }
}

/// The photos on this phone, read through PhotoKit (section 9.2's `PhotoKitSource`).
struct PhotoKitSource: PhotoSource {
    enum ClockReading: Sendable, Equatable {
        /// No original is opened: every clock is "not recorded". What the map uses.
        case never
        /// The EXIF of `addedWhenTaken` originals already on this device. Never a download.
        case localOriginals
    }

    let library: any PhotoLibraryReading
    var clockReading: ClockReading = .never
    var name = "the photos on this iPhone"

    var tells: OriginResolution { library.knowsArrival ? .arrivalOnly : .none }

    /// One pass over the window: every asset classified, nothing downloaded. Throws
    /// `PhotoSourceError(.accessDenied)` when the library may not be read, and
    /// `CancellationError` when cancelled.
    func scan(_ window: PhotoWindow = .everything,
              progress: @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> PhotoKitScan {
        let access = library.access()
        guard access.mayRead else {
            throw PhotoSourceError(.accessDenied, Self.sentence(access))
        }
        // Days on each photo's own clock, which is at most 14 h from UTC: two days of margin.
        func instant(_ d: Day, plusDays: Int) -> Date {
            Date(timeIntervalSince1970: Double(d.daysSince1970 + plusDays) * 86_400)
        }
        let from = window.since.map { instant($0, plusDays: -2) }
        let before = window.until.map { instant($0, plusDays: 3) }
        let raw = try await library.assets(createdFrom: from, before: before,
                                           wantsName: { PhotoKitPolicy.needsName($0) },
                                           progress: progress)
        try Task.checkCancellation()

        var leftOut = PhotoKitScan.LeftOut()
        var kept: [(LibraryAsset, Origin)] = []
        for a in raw {
            if a.kind == .other { leftOut.otherKinds += 1; continue }
            if a.shelf != .userLibrary { leftOut.sharedAlbums += 1; continue }
            if a.screenshot { leftOut.screenshots += 1; continue }
            guard let created = a.created else { leftOut.undated += 1; continue }
            // Before the clock is known, by UTC with a day of margin each way.
            let utcDay = Moment(unixSeconds: created.timeIntervalSince1970).day
            if let s = window.since, utcDay < s.adding(days: -1) { continue }
            if let u = window.until, utcDay > u.adding(days: 1) { continue }
            kept.append((a, PhotoKitPolicy.origin(a)))
        }

        var originals: [String: OriginalRead] = [:]
        if clockReading == .localOriginals {
            let ids = kept.filter { $0.1 == .addedWhenTaken }.map(\.0.id)
            if !ids.isEmpty { originals = try await library.localOriginals(of: ids) }
        }

        var clocks = PhotoKitScan.Clocks()
        var located: [PhotoAsset] = [], without: [DatedPhoto] = []
        for (a, origin) in kept {
            guard let created = a.created else { continue }
            let asked = clockReading == .localOriginals && origin == .addedWhenTaken
            let source = PhotoKitPolicy.clock(created: created,
                                              read: asked ? (originals[a.id] ?? .unreadable) : nil)
            switch source {
            case .recorded: clocks.recorded += 1
            case .notRecorded: clocks.notRecorded += 1
            case .notOnDevice: clocks.notOnDevice += 1
            case .degraded: clocks.degraded += 1
            case .unreadable: clocks.unreadable += 1
            case .notAsked: break
            }
            let zone = source.zone
            let utc = created.timeIntervalSince1970
            var meta: OriginalMetadata?
            if case .read(let m)? = originals[a.id] { meta = m }
            let photo = PhotoAsset(
                id: PhotoKitPolicy.uuid(a.id),
                taken: Moment(unixSeconds: utc + Double(zone ?? 0)),
                takenUTC: Moment(unixSeconds: utc), zone: zone,
                lat: a.latitude ?? 0, lon: a.longitude ?? 0, origin: origin,
                camera: meta?.model, originalName: a.originalName ?? "",
                selfie: meta?.lens?.localizedCaseInsensitiveContains("front") ?? false,
                favorite: a.favorite, video: a.kind == .video)
            guard window.contains(photo.date) else { continue }
            // No coordinate, or exactly (0, 0), places nothing; a latitude of 0 alone does.
            if let lat = a.latitude, let lon = a.longitude, !(lat == 0 && lon == 0) {
                located.append(photo)
            } else {
                without.append(DatedPhoto(id: photo.id, date: photo.date, origin: origin))
            }
        }
        located.sort { ($0.taken, $0.id) < ($1.taken, $1.id) }
        without.sort { ($0.date, $0.id) < ($1.date, $1.id) }
        return PhotoKitScan(access: access, knowsArrival: library.knowsArrival, read: raw.count,
                            located: located, withoutLocation: without, leftOut: leftOut,
                            clocks: clocks)
    }

    /// For a person: why the library may not be read.
    static func sentence(_ access: PhotoAccess) -> String {
        switch access {
        case .notDetermined: "photo access has not been asked for yet"
        case .denied: "photo access is turned off for Wanderfill"
        case .restricted: "photo access is restricted on this device"
        case .limited, .full: "photo access is allowed"
        }
    }

    // -- PhotoSource ---------------------------------------------------------------------------

    private func scanned(_ window: PhotoWindow) async throws(PhotoSourceError) -> PhotoKitScan {
        do {
            return try await scan(window)
        } catch let e as PhotoSourceError {
            throw e
        } catch {
            // A cancelled reading is not an empty library (R8).
            throw PhotoSourceError(.unreadable, "the library was not read to its end")
        }
    }

    func describe() async throws(PhotoSourceError) -> SourceDescription {
        let s = try await scanned(.everything)
        return SourceDescription(
            name: name, coverage: s.coverage, tellsOrigin: tells,
            localClock: clockReading == .localOriginals ? .recorded : .none,
            excludesReceived: true, excludesScreenshots: true,
            writeEligible: tells != .none && clockReading == .localOriginals)
    }

    func points(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoPoint] {
        PhotoPoint.aggregate(try await assets(in: window, origins: origins))
    }

    func assets(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoAsset] {
        let names = try Self.checked(origins, tells: tells)
        return try await scanned(window).located.filter { names?.contains($0.origin) ?? true }
    }

    func withoutLocation(in window: PhotoWindow, origins: Set<Origin>?)
        async throws(PhotoSourceError) -> [DatedPhoto] {
        let names = try Self.checked(origins, tells: tells)
        return try await scanned(window).withoutLocation.filter { names?.contains($0.origin) ?? true }
    }
}

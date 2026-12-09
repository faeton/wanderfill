import Foundation
import WanderModel

// Photo sources and provenance (docs/swift-rebuild.md, section 9; `sources/photos_app.py`).
//
// Everything a review knows about a photo comes through these types, whichever library
// it was read from: the Photos database on a Mac, PhotoKit on a phone, a file the Mac
// exported. The adapters live in `apple/`. They hand back these value types and nothing
// of their own: a `PHAsset` is not `Sendable`, and nothing here imports an Apple framework
// (R3).
//
// Three things every adapter has to say, and may not leave to a default (R8, R10):
//
// - whose a photo is (`Origin`). What cannot be told is `unknown`, which is never taken
//   for the owner's;
// - whether its clock is the local one where it was taken (`PhotoAsset.zone`). A clock
//   that was not recorded dates nothing;
// - what the source cannot see (`SourceDescription`): the days it covers, and whether it
//   can vouch for every photo of those days.

// -- whose ----------------------------------------------------------------------------------

/// Where a photo came from (`Origin` in `sources/photos_app.py`, and one more for a
/// phone). The raw values are the words the lists and the command line use.
public enum Origin: String, Sendable, Hashable, CaseIterable {
    /// The camera of a device signed in to this library: the importing app is the system
    /// Camera, or, where no app was recorded, the capture source says a camera of this
    /// library's own and nothing marks the photo as shared. Known from the Mac's Photos
    /// database only.
    case ownCamera = "own-camera"
    /// Imported by the Meta AI app from the owner's glasses. They have no GPS: each photo
    /// carries the paired phone's fix, which can be stale, so every one is held against
    /// the phone's own camera. Read only when the owner asks.
    case glasses
    /// AirDropped in (`com.apple.sharingd`).
    case airdrop
    /// Put in the library by another app: a messenger's save, a download.
    case other
    /// Nothing says. Not shown to be anybody's, and never the owner's by default.
    case unknown
    /// On a phone, where no importing app can be read: added to the library within a
    /// minute of being taken, under the camera's own file name, and not from a shared
    /// album (section 9.3, measured 2026-12-07 and 12-08). It keeps the camera's photos
    /// and lets in a photo AirDropped the minute it was taken, which the owner decided on
    /// 2026-12-08 proves the place as well: the sender stood beside them. Python does not
    /// have this origin; a list made from it is the phone's own.
    case addedWhenTaken = "added-when-taken"

    /// The five the Python package knows (`ORIGINS`), in its order.
    public static let python: [Origin] = [.ownCamera, .glasses, .airdrop, .other, .unknown]

    /// `CAMERAS`: a device of the owner's taking the picture, never a photo sent or saved
    /// from somebody else. Only these can show a day of a stay, and a review reads the
    /// glasses only when the owner asks.
    public static let cameras: Set<Origin> = [.ownCamera, .glasses]

    /// R12: the origins a plan may rest on without the owner asking for more. The glasses
    /// join them only on the owner's word (`--origin glasses`).
    public static let established: Set<Origin> = [.ownCamera, .addedWhenTaken]

    /// The Meta AI app, formerly Meta View (`GLASSES_PREFIX`).
    public static let glassesPrefix = "com.facebook.stella"

    /// `origin_of`: by the bundle id of the app that put the photo in the library.
    ///
    /// `captured` is whether, with no bundle id recorded, the library says a camera of
    /// its own devices took the photo and nothing marks it as shared. It is read only
    /// when the bundle id is missing: a bundle id always wins.
    public static func of(importer: String?, captured: Bool = false) -> Origin {
        guard let importer, !importer.isEmpty else { return captured ? .ownCamera : .unknown }
        if importer == "com.apple.camera" { return .ownCamera }
        if importer == "com.apple.sharingd" { return .airdrop }
        if importer.unicodeScalars.starts(with: glassesPrefix.unicodeScalars) { return .glasses }
        return .other
    }
}

/// How well a source can tell whose a photo is.
public enum OriginResolution: String, Sendable, Hashable, CaseIterable {
    /// The importing app and the capture source: every origin of `Origin.python`.
    case full
    /// The capture source only (a Photos library from before about 2024): `ownCamera`
    /// or `unknown`.
    case captureSourceOnly
    /// When and under what name a photo arrived (PhotoKit): `addedWhenTaken` or `unknown`.
    case arrivalOnly
    /// Nothing: every photo is `unknown`. A review prints that and refuses to plan.
    case none

    /// The origins such a source can name. A photo of any other is `unknown` there.
    public var origins: Set<Origin> {
        switch self {
        case .full: return Set(Origin.python)
        case .captureSourceOnly: return [.ownCamera, .unknown]
        case .arrivalOnly: return [.addedWhenTaken, .unknown]
        case .none: return [.unknown]
        }
    }
}

// -- when -----------------------------------------------------------------------------------

/// Whether a clock is the one where the photo was taken.
public enum ClockResolution: String, Sendable, Hashable, CaseIterable {
    /// The library recorded the offset from UTC with the photo.
    case recorded
    /// Worked out from the coordinate. Shown on the map, labelled; it supports no plan.
    case estimated
    /// No offset: the time is UTC, which is nobody's clock, and dates nothing.
    case none
}

public enum PhotoClock {
    /// `zone_fits`: whether a clock `zone` seconds ahead of UTC can be the local one at
    /// `lon`.
    ///
    /// At most four hours from the sun's, a day more or less apart being the same: the
    /// date line is not at 180 for everybody. A clock that does not fit can date a photo
    /// on the day before or after, so it dates nothing, and neither does one that was not
    /// recorded or is in no zone there is. What it cannot see is a clock from just across
    /// the date line, which shows the right hour of the wrong day.
    public static func zoneFits(_ zone: Int?, lon: Double) -> Bool {
        guard let zone, zone >= -12 * 3600, zone <= 14 * 3600 else { return false }
        // Python's `%` on floats: the sign of the divisor. A degree is four minutes.
        let x = Double(zone) - lon * 240 + 43200
        var mod = x.truncatingRemainder(dividingBy: 86400)
        if mod != 0, mod < 0 { mod += 86400 }
        return abs(mod - 43200) <= 4 * 3600
    }
}

// -- what a source cannot see ---------------------------------------------------------------

/// Why a source cannot vouch for every photo of the days it covers.
public enum CoverageHoles: Sendable, Hashable {
    /// It sees the whole library.
    case none
    /// Limited library access: the owner let the app see some photos and not others. A
    /// day with no photo here may have one there.
    case limitedAccess
    /// Something else the adapter knows of, in words for the review to print.
    case other(String)
}

/// The days a source has anything for, and whether it can vouch for all of them. A day
/// outside every span is one the source cannot see, which is not evidence that nothing
/// happened on it (AGENTS.md section 4).
public struct Coverage: Sendable, Hashable {
    /// First and last day of each stretch, on the photos' own clocks. Empty for a source
    /// with nothing in it, or one that has not been read.
    public let spans: [ClosedRange<Day>]
    public let holes: CoverageHoles

    public init(spans: [ClosedRange<Day>], holes: CoverageHoles = .none) {
        self.spans = spans
        self.holes = holes
    }

    public static let nothing = Coverage(spans: [])

    public func covers(_ day: Day) -> Bool { spans.contains { $0.contains(day) } }

    /// Whether any day of `year` is inside a span.
    public func sees(year: Int) -> Bool {
        spans.contains { $0.lowerBound.year <= year && year <= $0.upperBound.year }
    }
}

/// What a source is and what it can say (section 9.1, R10). Every review prints it.
public struct SourceDescription: Sendable, Hashable {
    /// For a person: "Photos library on this Mac", "the photos on this iPhone".
    public let name: String
    public let coverage: Coverage
    public let tellsOrigin: OriginResolution
    public let localClock: ClockResolution
    /// Photos somebody sent (a syndicated asset, a shared album) are left out by the
    /// source itself. They carry the sender's coordinate.
    public let excludesReceived: Bool
    /// A screenshot of a map is not a place.
    public let excludesScreenshots: Bool
    /// R12: whether a plan may rest on this source's photos at all. A track never is; a
    /// library that cannot tell an origin is not.
    public let writeEligible: Bool

    public init(name: String, coverage: Coverage, tellsOrigin: OriginResolution,
                localClock: ClockResolution, excludesReceived: Bool, excludesScreenshots: Bool,
                writeEligible: Bool) {
        self.name = name
        self.coverage = coverage
        self.tellsOrigin = tellsOrigin
        self.localClock = localClock
        self.excludesReceived = excludesReceived
        self.excludesScreenshots = excludesScreenshots
        self.writeEligible = writeEligible
    }
}

// -- the photos -----------------------------------------------------------------------------

/// One photo, kept whole (`PhotoAsset`): a dossier has to name files, and a review has to
/// say which photo put the owner where.
public struct PhotoAsset: Sendable, Hashable, Identifiable {
    /// The library's own identifier: `ZUUID` of the Photos database, the UUID at the
    /// front of a PhotoKit `localIdentifier`.
    public let id: String
    /// The clock where it was taken, which is what dates it. It does not order photos
    /// taken in different zones: over the date line the later photo can have the earlier
    /// clock. With no zone recorded this is UTC: ask `clockFits` before believing a date.
    public let taken: Moment
    /// The same instant in UTC: the one to sort by and to take a speed from. `nil` where
    /// a source has only the local clock.
    public let takenUTC: Moment?
    /// Seconds from UTC to `taken`. `nil` where none was recorded.
    public let zone: Int?
    /// `zone` was worked out from the coordinate and not recorded with the photo.
    public let zoneEstimated: Bool
    public let lat: Double
    public let lon: Double
    public let origin: Origin
    /// The bundle id of the app that put it in the library, where the library has one.
    public let importer: String?
    /// `ownCamera` by the capture source alone, with no app recorded (`captured`). The
    /// capture source says a camera of a device on this iCloud account, not whose: the
    /// reviews print the models, year by year, for the owner to see.
    public let byCaptureSource: Bool
    /// The camera model, where the library has it.
    public let camera: String?
    /// The name the file had when it arrived (`IMG_1234.HEIC`).
    public let originalName: String
    /// The library's own name for the place, where it has one.
    public let place: String
    /// Taken with the front camera.
    public let selfie: Bool
    public let favorite: Bool
    public let video: Bool
    /// Where the original is inside a Photos library on a Mac: empty elsewhere.
    public let directory: String
    public let filename: String
    /// What matches this photo on the owner's other devices (section 9.4), where known.
    public let cloudID: String?

    public init(id: String, taken: Moment, takenUTC: Moment?, zone: Int?, zoneEstimated: Bool = false,
                lat: Double, lon: Double, origin: Origin, importer: String? = nil,
                byCaptureSource: Bool = false, camera: String? = nil, originalName: String = "",
                place: String = "", selfie: Bool = false, favorite: Bool = false,
                video: Bool = false, directory: String = "", filename: String = "",
                cloudID: String? = nil) {
        self.id = id
        self.taken = taken
        self.takenUTC = takenUTC
        self.zone = zone
        self.zoneEstimated = zoneEstimated
        self.lat = lat
        self.lon = lon
        self.origin = origin
        self.importer = importer
        self.byCaptureSource = byCaptureSource
        self.camera = camera
        self.originalName = originalName
        self.place = place
        self.selfie = selfie
        self.favorite = favorite
        self.video = video
        self.directory = directory
        self.filename = filename
        self.cloudID = cloudID
    }

    /// As the Photos database gives one (`PhotosAppSource.assets`): the origin is
    /// `Origin.of(importer:captured:)`, and both clocks come from the absolute time and
    /// the recorded offset. `utcSeconds` is seconds since 1970; with no offset `taken` is
    /// UTC too, as in Python.
    public init(id: String, utcSeconds: Double, zone: Int?, lat: Double, lon: Double,
                importer: String?, captured: Bool, camera: String? = nil, originalName: String = "",
                place: String = "", selfie: Bool = false, favorite: Bool = false,
                video: Bool = false, directory: String = "", filename: String = "",
                cloudID: String? = nil) {
        let named = (importer ?? "").isEmpty ? nil : importer
        self.init(id: id, taken: Moment(unixSeconds: utcSeconds + Double(zone ?? 0)),
                  takenUTC: Moment(unixSeconds: utcSeconds), zone: zone, lat: lat, lon: lon,
                  origin: Origin.of(importer: named, captured: captured), importer: named,
                  byCaptureSource: captured && named == nil, camera: (camera ?? "").isEmpty ? nil : camera,
                  originalName: originalName, place: place, selfie: selfie, favorite: favorite,
                  video: video, directory: directory, filename: filename, cloudID: cloudID)
    }

    /// The local day it is dated to.
    public var date: Day { taken.day }

    public var clock: ClockResolution {
        zone == nil ? .none : (zoneEstimated ? .estimated : .recorded)
    }

    /// `zone_fits(zone, lon)`: whether its clock can be the local one where it is.
    public var clockFits: Bool { PhotoClock.zoneFits(zone, lon: lon) }

    /// The coordinate rounded to three decimals, about a hundred metres: what one
    /// resolve of the map serves (`key`).
    public var key: CoordKey { CoordKey(lat: lat, lon: lon) }
}

/// A coordinate rounded to three decimals, as Python's `round(x, 3)` rounds it.
public struct CoordKey: Sendable, Hashable {
    public let lat: Double
    public let lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = Self.round3(lat)
        self.lon = Self.round3(lon)
    }

    /// To the nearest of three decimals as the exact value says, a half to the even one:
    /// what printing with three decimals and reading that back does.
    public static func round3(_ x: Double) -> Double {
        guard x.isFinite else { return x }
        return Double(String(format: "%.3f", x)) ?? x
    }
}

/// One day at one place, with how many photos back it (`points()`): what an importer
/// wants, which does not care which photo put the owner there.
public struct PhotoPoint: Sendable, Hashable {
    public let day: Day
    public let lat: Double
    public let lon: Double
    /// How many photos of that day are at that rounded coordinate.
    public let count: Int

    public init(day: Day, lat: Double, lon: Double, count: Int) {
        self.day = day
        self.lat = lat
        self.lon = lon
        self.count = count
    }

    /// The points of some photos: one for each day and rounded coordinate, by day, then
    /// latitude, then longitude. For a source that has no query to do this for it. The
    /// Photos database rounds in SQL, which is not quite this rounding: its points come
    /// from its own query.
    public static func aggregate(_ assets: [PhotoAsset]) -> [PhotoPoint] {
        struct Key: Hashable {
            let day: Day
            let at: CoordKey
        }
        var counts: [Key: Int] = [:]
        for a in assets { counts[Key(day: a.date, at: a.key), default: 0] += 1 }
        return counts.map { PhotoPoint(day: $0.key.day, lat: $0.key.at.lat, lon: $0.key.at.lon, count: $0.value) }
            .sorted { ($0.day, $0.lat, $0.lon) < ($1.day, $1.lat, $1.lon) }
    }
}

/// A photo with no location (`DatedPhoto`): which it is, its own local day, and whose.
/// It is evidence of no place. But its day is a day with a photo, and that is all it is
/// for.
public struct DatedPhoto: Sendable, Hashable, Identifiable {
    public let id: String
    public let date: Day
    public let origin: Origin
    public let byCaptureSource: Bool

    public init(id: String, date: Day, origin: Origin, byCaptureSource: Bool = false) {
        self.id = id
        self.date = date
        self.origin = origin
        self.byCaptureSource = byCaptureSource
    }
}

// -- the protocol ---------------------------------------------------------------------------

/// The days to read, first and last, **on each photo's own clock**. Open at an end that
/// is `nil`.
///
/// Days and not instants, deliberately (section 9.1 first drew this as a `DateInterval`).
/// The days of a review are labelled in the clock where each photo was taken, so the cut
/// has to be drawn in it as well: cutting the absolute time at this device's midnight
/// trims or pads the edge days by the gap between the two zones, and Python dropped a
/// morning's photos that way before `WINDOW` was written.
public struct PhotoWindow: Sendable, Hashable {
    public let since: Day?
    public let until: Day?

    public init(since: Day? = nil, until: Day? = nil) {
        self.since = since
        self.until = until
    }

    public static let everything = PhotoWindow()

    public func contains(_ day: Day) -> Bool {
        if let since, day < since { return false }
        if let until, day > until { return false }
        return true
    }
}

/// What stops a photo source. One type, so a caller can tell "may not read" from "read,
/// and there is nothing": the second is not an error and the first is never an empty
/// library.
public struct PhotoSourceError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Kind: String, Sendable {
        /// The library may not be read: no Full Disk Access on a Mac, photo access denied
        /// or not yet asked on a phone. It stops here and does not fall back to another
        /// source (section 9.2).
        case accessDenied
        /// There is no library where it was looked for.
        case notFound
        /// It was read and is not what the reader knows: another schema, a damaged file.
        case unreadable
        /// The request cannot be met: no origin named, or one this source cannot tell.
        case refused
    }

    public let kind: Kind
    public let message: String

    public init(_ kind: Kind, _ message: String) {
        self.kind = kind
        self.message = message
    }

    public var description: String { message }
}

/// A library of photos (section 9.1).
///
/// `origins: nil` reads every origin. A set reads only those, in every reading alike, so
/// that the points and the photos cannot come to differ about which photos count. An
/// empty set is refused: a typo there would read as an empty library.
///
/// Not a filter to apply blind. Where a source cannot tell an origin the photo is
/// `unknown`, so asking for `ownCamera` of a library that records none drops the owner's
/// own photos: `describe().tellsOrigin` says, and a reading that came back empty from
/// such a library says nothing.
public protocol PhotoSource: Sendable {
    /// What it is and what it can see. `async`, and it may throw: the days a library
    /// covers are known only by reading it.
    func describe() async throws(PhotoSourceError) -> SourceDescription

    /// One point for each day and rounded coordinate: by day, latitude, longitude.
    func points(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoPoint]

    /// Every photo with a place, one each, by `taken`. Photos somebody sent, screenshots,
    /// photos in the bin and a coordinate of exactly (0, 0) are not among them; a
    /// latitude of 0 on its own is, for the equator runs through eight countries.
    func assets(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoAsset]

    /// The dated photos that have no coordinate, which the other two readings leave out:
    /// by day, then id.
    func withoutLocation(in window: PhotoWindow, origins: Set<Origin>?)
        async throws(PhotoSourceError) -> [DatedPhoto]
}

extension PhotoSource {
    /// `_origin_names`: the origins to keep, or the refusal. `nil` reads them all.
    public static func checked(_ origins: Set<Origin>?, tells: OriginResolution)
        throws(PhotoSourceError) -> Set<Origin>?
    {
        guard let origins else { return nil }
        guard !origins.isEmpty else {
            throw PhotoSourceError(.refused, "no origin named: name at least one, or none at all "
                + "to read them all")
        }
        let strangers = origins.subtracting(tells.origins)
        guard strangers.isEmpty else {
            let names = strangers.map(\.rawValue).sorted().joined(separator: ", ")
            throw PhotoSourceError(.refused, "this source cannot tell \(names) apart: it would "
                + "read as an empty library")
        }
        return origins
    }
}

/// `by_capture_source`: the photos that are `ownCamera` by capture source only, as year,
/// then camera model, then how many. The reviews print it: a model that was not the
/// owner's in a year is theirs to see and to turn off.
public func byCaptureSource(_ assets: [PhotoAsset]) -> [Int: [String: Int]] {
    var out: [Int: [String: Int]] = [:]
    for a in assets where a.byCaptureSource {
        out[a.date.year, default: [:]][a.camera ?? "(no model recorded)", default: 0] += 1
    }
    return out
}

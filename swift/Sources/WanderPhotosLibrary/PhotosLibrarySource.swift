import Foundation
import WanderModel
import WanderReview

// The Photos library of a Mac as a photo source: `sources/photos_app.py`, ported
// (docs/swift-rebuild.md, sections 9.1 and 9.2).
//
// It reads the library's database, `Photos.sqlite`, read-only and never in place: the file is
// copied aside with its `-wal` and `-shm` first, as Python's `_copy_database` does, since
// Photos has it open and the newest rows (the trip a traveller wants recorded) are in the
// WAL. The copy is opened read-only and `query_only`, and deleted after the reading.
//
// Where it runs: a Mac. SQLite is the system's (the `SQLite3` module of the macOS SDK, which
// links `libsqlite3`), so the module adds no dependency (section 4.3). On a platform with no
// `SQLite3` module (Linux, where CI builds the core) this module holds only
// `PhotosLibraries.reader`, which answers nil, and the commands that need a library say so.
//
// The queries are Python's, word for word, and so is what is done with each value they
// return; the conformance fixtures (`photos_library`) hold the two to each other over the
// databases the Python tests build. What differs, deliberately:
//
// - as a `PhotoSource` (`assets(in:origins:)` and the rest) an origin this library cannot
//   tell is refused (section 9.1): a library with no bundle id column asked for `airdrop`
//   would read as empty. The `read...` methods are Python's readings, which answer empty
//   there, and are what the fixtures replay;
// - `ROUND` and `date()` are those of the SQLite linked, as in Python. SQLite 3.53 rounds a
//   decimal half (1.9355 to three places) otherwise than 3.49 did, so a point at such a
//   coordinate depends on which SQLite each side links (the points only: a photo's own
//   coordinate is never rounded here).

/// The reader of a Photos library this build has.
public enum PhotosLibraries {
    /// The library at `path` (the `.photoslibrary` bundle), or nil where this build cannot
    /// read one: there is no SQLite here.
    public static func reader(_ path: String) -> (any PhotoSource)? {
        #if canImport(SQLite3)
        return PhotosLibrarySource(library: path)
        #else
        return nil
        #endif
    }
}

#if canImport(SQLite3)

/// `PhotosAppSource`: a Photos library on a Mac.
public struct PhotosLibrarySource: PhotoSource {
    /// The `.photoslibrary` bundle.
    public let library: String
    /// Decimal places the points are rounded to (`precision`): 3 is about 110 m.
    public let precision: Int

    public init(library: String, precision: Int = 3) {
        self.library = library
        self.precision = precision
    }

    /// What a reading learnt of the library's columns (`importer_column`, `capture_column`).
    public struct Columns: Sendable, Hashable {
        /// `ZIMPORTEDBYBUNDLEIDENTIFIER`: the app that put each photo in.
        public let importer: Bool
        /// `ZIMPORTEDBY`: the capture source, which Photos recorded before the app.
        public let capture: Bool

        /// `records_origin`: whether the library can say of any photo whose it is.
        public var recordsOrigin: Bool { importer || capture }

        public var tellsOrigin: OriginResolution {
            importer ? .full : (capture ? .captureSourceOnly : .none)
        }
    }

    /// A reading, and what it learnt of the columns on the way.
    public struct Reading<Value: Sendable>: Sendable {
        public let value: Value
        public let columns: Columns
    }

    /// `str(library / "database" / "Photos.sqlite")`
    public var databasePath: String { Self.joined(library, "database", "Photos.sqlite") }

    // -- the protocol ------------------------------------------------------------------------

    public func describe() async throws(PhotoSourceError) -> SourceDescription {
        let (columns, days) = try read(nil, strict: false) { db, _ throws(PhotoSourceError) in
            let rows = try run(db, Self.coverageQuery, ["epoch": .integer(Bounds.epoch)])
            guard let row = rows.first, case .text(let first) = row[0], case .text(let last) = row[1],
                  let a = try? Day.fromisoformat(JSONString(first)),
                  let b = try? Day.fromisoformat(JSONString(last)) else { return [ClosedRange<Day>]() }
            return [a...b]
        }
        return SourceDescription(
            name: "the Photos library at \(library)", coverage: Coverage(spans: days),
            tellsOrigin: columns.tellsOrigin, localClock: .recorded,
            // A photo sent in Messages (saved type 12) and a screenshot are left out by
            // every reading; a shared album's photo is read, and is `unknown`.
            excludesReceived: true, excludesScreenshots: true,
            writeEligible: columns.tellsOrigin != .none)
    }

    public func points(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoPoint] {
        try readPoints(in: window, origins: origins, strict: true).value
    }

    public func assets(in window: PhotoWindow, origins: Set<Origin>?) async throws(PhotoSourceError) -> [PhotoAsset] {
        try readAssets(in: window, origins: origins, strict: true).value
    }

    public func withoutLocation(in window: PhotoWindow, origins: Set<Origin>?)
        async throws(PhotoSourceError) -> [DatedPhoto]
    {
        try readWithoutLocation(in: window, origins: origins, strict: true).value
    }

    // -- Python's readings -------------------------------------------------------------------

    /// `assets()`: every photo with a place, one each, by its own clock. With `strict`, an
    /// origin this library cannot tell is refused, as the protocol has it; without, it reads
    /// as Python does.
    public func readAssets(in window: PhotoWindow, origins: Set<Origin>?, strict: Bool = false)
        throws(PhotoSourceError) -> Reading<[PhotoAsset]>
    {
        let (columns, value) = try read(origins, strict: strict) { db, sql throws(PhotoSourceError) in
            var out: [PhotoAsset] = []
            for r in try run(db, sql.assets, Bounds.of(window)) {
                out.append(try converted { () throws(PythonRaised) in try Self.asset(r) })
            }
            return out
        }
        return Reading(value: value, columns: columns)
    }

    /// `points()`: one for each day and coordinate rounded by the database.
    public func readPoints(in window: PhotoWindow, origins: Set<Origin>?, strict: Bool = false)
        throws(PhotoSourceError) -> Reading<[PhotoPoint]>
    {
        let (columns, value) = try read(origins, strict: strict) { db, sql throws(PhotoSourceError) in
            var parameters = Bounds.of(window)
            parameters["precision"] = .integer(Int64(precision))
            var out: [PhotoPoint] = []
            for r in try run(db, sql.points, parameters) {
                out.append(try converted { () throws(PythonRaised) in
                    PhotoPoint(day: try Self.day(r[0]), lat: try r[1].double(), lon: try r[2].double(),
                               count: Int(exactly: try r[3].double()) ?? 0)
                })
            }
            return out
        }
        return Reading(value: value, columns: columns)
    }

    /// `without_location()`: the dated photos with no coordinate, by day, then id.
    public func readWithoutLocation(in window: PhotoWindow, origins: Set<Origin>?, strict: Bool = false)
        throws(PhotoSourceError) -> Reading<[DatedPhoto]>
    {
        let (columns, value) = try read(origins, strict: strict) { db, sql throws(PhotoSourceError) in
            var out: [DatedPhoto] = []
            for r in try run(db, sql.dated, Bounds.of(window)) {
                out.append(try converted { () throws(PythonRaised) in
                    let origin = try PythonOrigin.of(r[2], captured: r[3])
                    return DatedPhoto(id: r[0].pyStr, date: try Self.day(r[1]), origin: origin,
                                      byCaptureSource: origin == .ownCamera && r[2].isNoneOrEmpty)
                })
            }
            return out
        }
        return Reading(value: value, columns: columns)
    }

    // -- the reading -------------------------------------------------------------------------

    /// The three queries, filled in for one library's columns (`_read`'s `sql.format`).
    struct Queries {
        let assets: String
        let points: String
        let dated: String
    }

    /// `_read`: the origins checked, the database copied and opened, its columns looked at,
    /// the queries filled in for them, and `body` run on the copy.
    private func read<T>(_ origins: Set<Origin>?, strict: Bool,
                         _ body: (SQLiteDatabase, Queries) throws(PhotoSourceError) -> T)
        throws(PhotoSourceError) -> (Columns, T)
    {
        let names = try Self.originNames(origins)
        let folder = try Self.temporaryFolder()
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let copy = try copyDatabase(into: folder)
        return try sqlite { () throws(SQLiteError) -> Result<(Columns, T), PhotoSourceError> in
            let db = try SQLiteDatabase(readOnly: copy)
            _ = try db.rows("PRAGMA query_only = 1")
            let aa = try db.columns(of: "ZADDITIONALASSETATTRIBUTES")
            let columns = Columns(importer: aa.contains("ZIMPORTEDBYBUNDLEIDENTIFIER"),
                                  capture: aa.contains("ZIMPORTEDBY"))
            if strict {
                do throws(PhotoSourceError) {
                    _ = try Self.checked(origins, tells: columns.tellsOrigin)
                } catch {
                    return .failure(error)
                }
            }
            let importer = columns.importer ? "aa.ZIMPORTEDBYBUNDLEIDENTIFIER" : "NULL"
            let captured = try Self.captured(db, aa: aa)
            var origin = ""
            if let names {
                try db.registerOriginOf()
                let keep = names.map { "'\($0)'" }.joined(separator: ", ")
                origin = "  AND origin_of(\(importer), \(captured)) IN (\(keep))\n"
            }
            var tables = Set<String>()
            for row in try db.rows("SELECT name FROM sqlite_master") {
                if case .text(let name) = row[0] { tables.insert(name) }
            }
            var hasModel = false
            if tables.contains("ZEXTENDEDATTRIBUTES") {
                hasModel = try db.columns(of: "ZEXTENDEDATTRIBUTES").contains("ZCAMERAMODEL")
            }
            let (camera, cameraJoin) = hasModel
                ? ("e.ZCAMERAMODEL", "LEFT JOIN ZEXTENDEDATTRIBUTES e ON e.ZASSET = a.Z_PK\n") : ("NULL", "")
            func fill(_ sql: String) -> String {
                sql.replacingOccurrences(of: "{importer}", with: importer)
                    .replacingOccurrences(of: "{captured}", with: captured)
                    .replacingOccurrences(of: "{origin}", with: origin)
                    .replacingOccurrences(of: "{camera_join}", with: cameraJoin)
                    .replacingOccurrences(of: "{camera}", with: camera)
            }
            let sql = Queries(assets: fill(Self.assetQuery), points: fill(Self.pointQuery),
                              dated: fill(Self.datedQuery))
            do throws(PhotoSourceError) {
                return .success((columns, try body(db, sql)))
            } catch {
                return .failure(error)
            }
        }.get()
    }

    /// `_origin_names`: nil reads them all; an empty set, or one Python does not know, is
    /// refused in Python's words, before anything is read.
    static func originNames(_ origins: Set<Origin>?) throws(PhotoSourceError) -> [String]? {
        guard let origins else { return nil }
        let names = origins.map(\.rawValue).sorted()
        guard !origins.isEmpty, origins.isSubset(of: Set(Origin.python)) else {
            let shown = names.isEmpty ? "frozenset()"
                : "frozenset({" + names.map { "'\($0)'" }.joined(separator: ", ") + "})"
            throw PhotoSourceError(.refused, "origins=\(shown): name at least one, each of them one of "
                + Origin.python.map(\.rawValue).joined(separator: ", ") + "; None reads them all")
        }
        return names
    }

    /// `_copy_database`: the database and whichever of its `-wal` and `-shm` there are,
    /// copied into `folder`. The path of the copy.
    private func copyDatabase(into folder: String) throws(PhotoSourceError) -> String {
        let source = databasePath
        let fm = FileManager.default
        guard fm.fileExists(atPath: source) else {
            throw PhotoSourceError(.notFound, "no Photos database at \(source)")
        }
        let copy = folder + "/Photos.sqlite"
        for suffix in ["", "-wal", "-shm"] {
            guard suffix.isEmpty || fm.fileExists(atPath: source + suffix) else { continue }
            do {
                try fm.copyItem(atPath: source + suffix, toPath: copy + suffix)
            } catch {
                throw Self.copyFailure(source + suffix, error)
            }
        }
        return copy
    }

    /// A copy refused for want of permission is Full Disk Access not granted to this
    /// terminal: it stops, and never reads as an empty library (section 9.2).
    static func copyFailure(_ path: String, _ error: any Error) -> PhotoSourceError {
        let ns = error as NSError
        let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        let posix = [ns, underlying].compactMap { $0 }.first { $0.domain == NSPOSIXErrorDomain }?.code
        let denied = posix == Int(EPERM) || posix == Int(EACCES)
            || (ns.domain == NSCocoaErrorDomain && ns.code == CocoaError.fileReadNoPermission.rawValue)
        if denied {
            return PhotoSourceError(.accessDenied, "\(path) cannot be read: permission denied. Reading the "
                + "Photos library needs Full Disk Access for this terminal (System Settings, Privacy & "
                + "Security, Full Disk Access)")
        }
        return PhotoSourceError(.unreadable, "\(path) cannot be copied: \(ns.localizedDescription)")
    }

    private static func temporaryFolder() throws(PhotoSourceError) -> String {
        let base = FileManager.default.temporaryDirectory.path
        var template = Array((base + "/wanderfill-photos-XXXXXXXX").utf8CString)
        let made = template.withUnsafeMutableBufferPointer { mkdtemp($0.baseAddress!) }
        guard made != nil else {
            throw PhotoSourceError(.unreadable, "no temporary folder to copy the database into: "
                + String(cString: strerror(errno)))
        }
        return template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// `_captured`: SQL that is 1 where the capture source says this library's own camera
    /// and nothing says shared, and `0` in a library with no capture source.
    static func captured(_ db: SQLiteDatabase, aa: Set<String>) throws(SQLiteError) -> String {
        guard aa.contains("ZIMPORTEDBY") else { return "0" }
        let a = try db.columns(of: "ZASSET")
        var parts = ["COALESCE(aa.ZIMPORTEDBY, 0) IN (1, 2)"]
        if aa.contains("ZSHARECONTRIBUTORUSERIDENTIFIER") {
            parts.append("aa.ZSHARECONTRIBUTORUSERIDENTIFIER IS NULL")
        }
        // Every mark of sharing the schema has, each read where the column exists. Any one
        // of them keeps the photo `unknown`.
        if a.contains("ZLIBRARYSCOPESHARESTATE") { parts.append("COALESCE(a.ZLIBRARYSCOPESHARESTATE, 0) = 0") }
        if a.contains("ZLIBRARYSCOPE") { parts.append("a.ZLIBRARYSCOPE IS NULL") }
        if a.contains("ZCLOUDOWNERHASHEDPERSONID") { parts.append("a.ZCLOUDOWNERHASHEDPERSONID IS NULL") }
        if a.contains("ZCOLLECTIONSHARE") { parts.append("a.ZCOLLECTIONSHARE IS NULL") }
        if a.contains("ZSAVEDASSETTYPE") { parts.append("COALESCE(a.ZSAVEDASSETTYPE, 0) <> 4") }
        return "(CASE WHEN " + parts.joined(separator: " AND ") + " THEN 1 ELSE 0 END)"
    }

    // -- one row -----------------------------------------------------------------------------

    /// A row of `assetQuery` as `assets()` makes a `PhotoAsset` of it.
    static func asset(_ r: [SQLValue]) throws(PythonRaised) -> PhotoAsset {
        // uuid, ts, lat, lon, directory, filename, original_name, capture_device, favorite,
        // kind, place, importer, captured, utc, zone, camera
        let importer: String? = r[11].isNoneOrEmpty ? nil : r[11].pyStr
        let captured = r[12].equalsOne
        let camera: String? = r[15].isNoneOrEmpty ? nil : r[15].pyStr
        return PhotoAsset(
            id: r[0].pyStr,
            // `ts` is already the clock where the photo was taken: the query added the zone.
            taken: Moment(unixSeconds: try r[1].double()), takenUTC: Moment(unixSeconds: try r[13].double()),
            zone: try r[14].zone(), lat: try r[2].double(), lon: try r[3].double(),
            origin: Origin.of(importer: importer, captured: captured), importer: importer,
            byCaptureSource: captured && importer == nil, camera: camera,
            originalName: r[6].or(r[5]).or(.text("")).pyStr, place: r[10].or(.text("")).pyStr,
            selfie: try r[7].or(.integer(0)).intIsOne(), favorite: r[8].truthy,
            video: try r[9].or(.integer(0)).intIsOne(), directory: r[4].or(.text("")).pyStr,
            filename: r[5].or(.text("")).pyStr)
    }

    /// `date.fromisoformat(day)` of what `date(..., 'unixepoch')` gave.
    static func day(_ v: SQLValue) throws(PythonRaised) -> Day {
        guard case .text(let s) = v else {
            throw PythonRaised(type: "TypeError", message: "fromisoformat: argument must be str")
        }
        do {
            return try Day.fromisoformat(JSONString(s))
        } catch {
            throw PythonRaised(type: "ValueError", message: "Invalid isoformat string: \(Py.repr(JSONString(s)))")
        }
    }

    // -- helpers -----------------------------------------------------------------------------

    /// `_bounds`: the named parameters of `WINDOW`.
    enum Bounds {
        static let day = 86_400.0
        /// `APPLE_EPOCH_OFFSET`: 2001-01-01 in unix seconds, bound as an integer as Python's is.
        static let epoch: Int64 = 978_307_200

        static func of(_ window: PhotoWindow) -> [String: SQLValue] {
            // `_wall_clock`: midnight starting the day, on a wall clock. Unset bounds are open.
            let lo = window.since.map { Double($0.daysSince1970) * Self.day } ?? -.infinity
            let hi = window.until.map { Double($0.daysSince1970 + 1) * Self.day } ?? .infinity
            return ["epoch": .integer(Self.epoch), "lo": .real(lo), "hi": .real(hi),
                    "coarse_lo": .real(lo - Double(Self.epoch) - Self.day),
                    "coarse_hi": .real(hi - Double(Self.epoch) + Self.day)]
        }
    }

    private func run(_ db: SQLiteDatabase, _ sql: String, _ parameters: [String: SQLValue])
        throws(PhotoSourceError) -> [[SQLValue]]
    {
        do {
            return try db.rows(sql, parameters)
        } catch {
            throw PhotoSourceError(.unreadable, error.message)
        }
    }

    private func sqlite<T>(_ body: () throws(SQLiteError) -> T) throws(PhotoSourceError) -> T {
        do {
            return try body()
        } catch {
            throw PhotoSourceError(.unreadable, error.message)
        }
    }

    private func converted<T>(_ body: () throws(PythonRaised) -> T) throws(PhotoSourceError) -> T {
        do {
            return try body()
        } catch {
            throw PhotoSourceError(.unreadable, "\(error.type): \(error.message)")
        }
    }

    /// `Path(a) / b / c` as `str()` shows it: empty and `.` parts dropped, no slash at the end.
    static func joined(_ parts: String...) -> String {
        let absolute = parts.first?.hasPrefix("/") ?? false
        let pieces = parts.flatMap { $0.split(separator: "/") }.filter { $0 != "." }
        let body = pieces.joined(separator: "/")
        return absolute ? "/" + body : (body.isEmpty ? "." : body)
    }

    // -- the SQL, as photos_app.py has it ----------------------------------------------------

    static let placed = """

      a.ZLATITUDE BETWEEN -90 AND 90
      AND a.ZLONGITUDE BETWEEN -180 AND 180
      AND NOT (a.ZLATITUDE = 0 AND a.ZLONGITUDE = 0)

    """
    static let kept = """

      a.ZTRASHEDSTATE = 0
      AND COALESCE(a.ZSAVEDASSETTYPE, 0) != 12
      AND NOT (a.ZKIND = 0 AND a.ZKINDSUBTYPE = 10)

    """
    /// `MINE`: the photos that are actually yours and actually places.
    static let mine = placed + "  AND " + kept
    /// `LOCAL`: wall-clock time where the photo was taken.
    static let local = "a.ZDATECREATED + :epoch + COALESCE(aa.ZTIMEZONEOFFSET, 0)"
    /// `WINDOW`: the window drawn in each photo's own clock, and a day wider on the absolute
    /// time, there only so the index narrows the scan.
    static let window = """

      AND a.ZDATECREATED >= :coarse_lo
      AND a.ZDATECREATED < :coarse_hi
      AND \(local) >= :lo
      AND \(local) < :hi

    """
    /// `QUERY`
    static let pointQuery = """

    SELECT date(\(local), 'unixepoch')                 AS day,
           ROUND(a.ZLATITUDE, :precision)                      AS lat,
           ROUND(a.ZLONGITUDE, :precision)                     AS lon,
           COUNT(*)                                   AS assets
    FROM ZASSET a
    LEFT JOIN ZADDITIONALASSETATTRIBUTES aa ON aa.ZASSET = a.Z_PK
    WHERE \(mine)
    \(window){origin}GROUP BY day, lat, lon
    ORDER BY day, lat, lon

    """
    /// `ASSET_QUERY`
    static let assetQuery = """

    SELECT a.ZUUID                                    AS uuid,
           \(local)                                    AS ts,
           a.ZLATITUDE                                AS lat,
           a.ZLONGITUDE                               AS lon,
           a.ZDIRECTORY                               AS directory,
           a.ZFILENAME                                AS filename,
           aa.ZORIGINALFILENAME                       AS original_name,
           COALESCE(aa.ZCAMERACAPTUREDEVICE, 0)       AS capture_device,
           COALESCE(a.ZFAVORITE, 0)                   AS favorite,
           a.ZKIND                                    AS kind,
           m.ZTITLE                                   AS place,
           {importer}                               AS importer,
           {captured}                               AS captured,
           a.ZDATECREATED + :epoch                    AS utc,
           aa.ZTIMEZONEOFFSET                         AS zone,
           {camera}                                 AS camera
    FROM ZASSET a
    LEFT JOIN ZADDITIONALASSETATTRIBUTES aa ON aa.ZASSET = a.Z_PK
    LEFT JOIN ZMOMENT m ON m.Z_PK = a.ZMOMENT
    {camera_join}WHERE \(mine)
    \(window){origin}ORDER BY ts

    """
    /// `DATED_QUERY`: the photos that `MINE` leaves out for their coordinate and for nothing
    /// else.
    static let datedQuery = """

    SELECT a.ZUUID, date(\(local), 'unixepoch'), {importer}, {captured}
    FROM ZASSET a
    LEFT JOIN ZADDITIONALASSETATTRIBUTES aa ON aa.ZASSET = a.Z_PK
    WHERE COALESCE((\(placed)), 0) = 0
      AND \(kept)
    \(window){origin}ORDER BY 2, 1

    """
    /// The first and last day of a photo the readings keep, with a place or without: the
    /// days the library covers. Not in Python, which has no `describe()`.
    static let coverageQuery = """
    SELECT MIN(day), MAX(day) FROM (
      SELECT date(\(local), 'unixepoch') AS day
      FROM ZASSET a
      LEFT JOIN ZADDITIONALASSETATTRIBUTES aa ON aa.ZASSET = a.Z_PK
      WHERE a.ZDATECREATED IS NOT NULL AND \(kept))
    """
}
#endif

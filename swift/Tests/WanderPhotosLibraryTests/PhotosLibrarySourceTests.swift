import Foundation
import Testing
@testable import WanderPhotosLibrary
import WanderReview

#if canImport(SQLite3)
import SQLite3
import WanderModel

// `PhotosLibrarySource` beyond what the fixtures replay: the copy of a live database with
// its WAL, a copy refused for permission, what `describe()` says of a library, and the
// protocol's refusals. Every library here is a database this test writes under a temporary
// folder; nothing opens a real one.

/// A Photos library with the columns the reader looks for, made in a folder of its own.
private final class TestLibrary {
    let root: String
    let path: String
    private(set) var db: OpaquePointer?

    init(importer: Bool = true, capture: Bool = true) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("wf-photos-test-\(UUID().uuidString)").path
        path = root + "/lib.photoslibrary"
        try FileManager.default.createDirectory(atPath: path + "/database", withIntermediateDirectories: true)
        guard sqlite3_open_v2(path + "/database/Photos.sqlite", &db,
                              SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            throw TestError.sqlite("open")
        }
        try exec("""
            CREATE TABLE ZASSET (Z_PK INTEGER PRIMARY KEY, ZUUID VARCHAR, ZDATECREATED TIMESTAMP,
                ZLATITUDE FLOAT, ZLONGITUDE FLOAT, ZDIRECTORY VARCHAR, ZFILENAME VARCHAR,
                ZFAVORITE INTEGER, ZKIND INTEGER, ZKINDSUBTYPE INTEGER, ZTRASHEDSTATE INTEGER,
                ZSAVEDASSETTYPE INTEGER, ZMOMENT INTEGER);
            CREATE TABLE ZADDITIONALASSETATTRIBUTES (Z_PK INTEGER PRIMARY KEY, ZASSET INTEGER,
                ZTIMEZONEOFFSET INTEGER, ZORIGINALFILENAME VARCHAR, ZCAMERACAPTUREDEVICE INTEGER
                \(importer ? ", ZIMPORTEDBYBUNDLEIDENTIFIER VARCHAR" : "")
                \(capture ? ", ZIMPORTEDBY INTEGER" : ""));
            CREATE TABLE ZMOMENT (Z_PK INTEGER PRIMARY KEY, ZTITLE VARCHAR);
            """)
    }

    deinit {
        sqlite3_close_v2(db)
        try? FileManager.default.removeItem(atPath: root)
    }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw TestError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    /// One photo: `utc` as seconds since 1970, a zone, a place (nil for none), the importer.
    func add(_ pk: Int, utc: Double, zone: Int? = 0, lat: Double? = 10, lon: Double? = 20,
             importer: String? = "com.apple.camera", by: Int? = 1) throws {
        func sql(_ v: Double?) -> String { v.map { "\($0)" } ?? "NULL" }
        try exec("""
            INSERT INTO ZASSET VALUES (\(pk), 'p\(pk)', \(utc - 978_307_200), \(sql(lat)), \(sql(lon)),
                'A', 'IMG_\(pk).HEIC', 0, 0, 0, 0, 3, NULL)
            """)
        var columns = "Z_PK, ZASSET, ZTIMEZONEOFFSET, ZORIGINALFILENAME, ZCAMERACAPTUREDEVICE"
        var values = "\(pk), \(pk), \(zone.map(String.init) ?? "NULL"), 'IMG_\(pk).HEIC', 0"
        if hasColumn("ZIMPORTEDBYBUNDLEIDENTIFIER") {
            columns += ", ZIMPORTEDBYBUNDLEIDENTIFIER"
            values += ", " + (importer.map { "'\($0)'" } ?? "NULL")
        }
        if hasColumn("ZIMPORTEDBY") {
            columns += ", ZIMPORTEDBY"
            values += ", " + (by.map(String.init) ?? "NULL")
        }
        try exec("INSERT INTO ZADDITIONALASSETATTRIBUTES (\(columns)) VALUES (\(values))")
    }

    private func hasColumn(_ name: String) -> Bool {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "PRAGMA table_info(ZADDITIONALASSETATTRIBUTES)", -1, &stmt, nil)
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if String(cString: sqlite3_column_text(stmt, 1)) == name { return true }
        }
        return false
    }

    func close() {
        sqlite3_close_v2(db)
        db = nil
    }

    var files: [String: Data] {
        let folder = path + "/database"
        var out: [String: Data] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
            out[name] = FileManager.default.contents(atPath: folder + "/" + name)
        }
        return out
    }
}

private enum TestError: Error { case sqlite(String) }

/// 2025-07-14 12:00 UTC
private let noon = 1_752_494_400.0

@Test func aLiveDatabaseIsReadWithItsWALAndLeftAsItWas() async throws {
    let lib = try TestLibrary()
    try lib.add(1, utc: noon)
    try lib.exec("PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;")
    try lib.add(2, utc: noon + 86_400, lat: 11, lon: 21)  // only in the WAL, the writer still open
    let wal = try #require(lib.files["Photos.sqlite-wal"])
    #expect(!wal.isEmpty)
    let before = lib.files
    let assets = try await PhotosLibrarySource(library: lib.path).assets(in: .everything, origins: nil)
    #expect(assets.map(\.id) == ["p1", "p2"])
    #expect(lib.files == before)
}

@Test func describeSaysWhatTheLibraryCanTell() async throws {
    let full = try TestLibrary()
    try full.add(1, utc: noon)
    try full.add(2, utc: noon + 3 * 86_400, lat: nil, lon: nil)  // no place, still a day it saw
    try full.add(3, utc: noon - 86_400 + 3600, zone: -7200)     // 13 Jul by its own clock
    var d = try await PhotosLibrarySource(library: full.path).describe()
    #expect(d.coverage.spans == [Day(2025, 7, 13)...Day(2025, 7, 17)])
    #expect(d.tellsOrigin == .full && d.writeEligible && d.localClock == .recorded)
    #expect(d.excludesReceived && d.excludesScreenshots)

    let capture = try TestLibrary(importer: false)
    try capture.add(1, utc: noon)
    d = try await PhotosLibrarySource(library: capture.path).describe()
    #expect(d.tellsOrigin == .captureSourceOnly && d.writeEligible)

    let mute = try TestLibrary(importer: false, capture: false)
    d = try await PhotosLibrarySource(library: mute.path).describe()
    #expect(d.tellsOrigin == OriginResolution.none && !d.writeEligible)
    #expect(d.coverage.spans.isEmpty)
}

@Test func anOriginTheLibraryCannotTellIsRefusedAndNotReadAsNothing() async throws {
    let lib = try TestLibrary(importer: false)
    try lib.add(1, utc: noon, by: 1)
    try lib.add(2, utc: noon, by: 8)
    let source = PhotosLibrarySource(library: lib.path)
    // Python's reading answers nothing; the protocol refuses (section 9.1).
    #expect(try source.readAssets(in: .everything, origins: [.airdrop]).value.isEmpty)
    await #expect(throws: PhotoSourceError.self) {
        _ = try await source.assets(in: .everything, origins: [.airdrop])
    }
    let own = try await source.assets(in: .everything, origins: [.ownCamera])
    #expect(own.map(\.id) == ["p1"] && own[0].byCaptureSource)
    let unknown = try await source.points(in: .everything, origins: [.unknown])
    #expect(unknown.map(\.count) == [1])
}

@Test func theRefusalsAreInPythonsWords() async throws {
    let lib = try TestLibrary()
    try lib.add(1, utc: noon)
    let source = PhotosLibrarySource(library: lib.path)
    do {
        _ = try await source.assets(in: .everything, origins: [])
        Issue.record("an empty set of origins was read")
    } catch {
        #expect(error.kind == .refused)
        #expect(error.message == "origins=frozenset(): name at least one, each of them one of own-camera, "
            + "glasses, airdrop, other, unknown; None reads them all")
    }
    do {
        _ = try await source.withoutLocation(in: .everything, origins: [.addedWhenTaken])
        Issue.record("an origin of the phone's was read")
    } catch {
        #expect(error.kind == .refused && error.message.hasPrefix("origins=frozenset({'added-when-taken'}): "))
    }
    let missing = PhotosLibrarySource(library: lib.root + "/nowhere.photoslibrary/")
    do {
        _ = try await missing.points(in: .everything, origins: nil)
        Issue.record("a library that is not there was read")
    } catch {
        #expect(error.kind == .notFound)
        #expect(error.message == "no Photos database at \(lib.root)/nowhere.photoslibrary/database/Photos.sqlite")
    }
}

@Test func aDatabaseThatMayNotBeReadIsAccessDeniedNotEmpty() async throws {
    let lib = try TestLibrary()
    try lib.add(1, utc: noon)
    lib.close()
    let file = lib.path + "/database/Photos.sqlite"
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file) }
    guard FileManager.default.contents(atPath: file) == nil else { return }  // running as root
    do {
        _ = try await PhotosLibrarySource(library: lib.path).assets(in: .everything, origins: nil)
        Issue.record("an unreadable database was read")
    } catch {
        #expect(error.kind == .accessDenied)
        #expect(error.message.contains("Full Disk Access"))
    }
}

@Test func aFileThatIsNotADatabaseIsUnreadable() async throws {
    let lib = try TestLibrary()
    lib.close()
    try Data(repeating: 0x41, count: 4096).write(to: URL(fileURLWithPath: lib.path + "/database/Photos.sqlite"))
    do {
        _ = try await PhotosLibrarySource(library: lib.path).describe()
        Issue.record("a file that is not a database was described")
    } catch {
        #expect(error.kind == .unreadable && error.message == "file is not a database")
    }
}

/// `test_the_source_excludes_photos_you_did_not_take` and
/// `test_the_equator_is_not_a_missing_location` of `tests/test_evidence.py`, on Swift's
/// `MINE`.
@Test func mineLeavesOutWhatIsNotYoursAndKeepsTheEquator() {
    let mine = PhotosLibrarySource.mine
    #expect(mine.contains("ZSAVEDASSETTYPE"))
    #expect(mine.contains("ZKINDSUBTYPE = 10"))
    #expect(!mine.contains("a.ZLATITUDE != 0"))
    #expect(mine.contains("NOT (a.ZLATITUDE = 0 AND a.ZLONGITUDE = 0)"))
}

/// `test_unset_bounds_are_open` of `tests/test_quirks.py`, which is not recorded: its library
/// holds the time it ran. No `since` reaches a scanned 1965 print; no `until` reaches a photo
/// whose own clock is already tomorrow.
@Test func unsetBoundsAreOpen() async throws {
    let lib = try TestLibrary()
    try lib.add(1, utc: -144_676_800, zone: 0, lat: 51.5, lon: -0.12)  // 1965-06-01 12:00 UTC
    try lib.add(2, utc: Date().timeIntervalSince1970 - 300, zone: 14 * 3600, lat: 1.87, lon: -157.4)
    let assets = try await PhotosLibrarySource(library: lib.path).assets(in: .everything, origins: nil)
    #expect(assets.map(\.id) == ["p1", "p2"])
    #expect(assets[0].date == Day(1965, 6, 1))
}

@Test func thePathIsShownAsPythonsPathShowsIt() {
    #expect(PhotosLibrarySource.joined("/a//b/./c/", "database", "Photos.sqlite") == "/a/b/c/database/Photos.sqlite")
    #expect(PhotosLibrarySource.joined("lib", "database", "Photos.sqlite") == "lib/database/Photos.sqlite")
}

#else

@Test func withoutSQLiteThereIsNoReader() {
    #expect(PhotosLibraries.reader("/nowhere.photoslibrary") == nil)
}

#endif

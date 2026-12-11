import ImageIO
import Photos
import UniformTypeIdentifiers
import WanderModel
import WanderReview
import XCTest
@testable import Wanderfill

// Section 9.3's policy, from made-up assets and EXIF: no library, no network. The places are
// invented, near the island the other fixtures use (-27.1, -109.4).

private final class FakeLibrary: PhotoLibraryReading, @unchecked Sendable {
    private let lock = NSLock()
    var knowsArrival = true
    var state: PhotoAccess
    var grantOnRequest: PhotoAccess
    var items: [LibraryAsset]
    var names: [String: String]
    var originals: [String: OriginalRead]
    var slow = false
    /// How long the next readings take, one value per reading (none: at once).
    var delays: [Duration] = []
    private var onChange: (@Sendable () -> Void)?
    private(set) var namesRead: [String] = []
    private(set) var originalsAsked: [String] = []
    private(set) var requests = 0
    private(set) var fetches: [(Date?, Date?)] = []

    init(_ items: [LibraryAsset] = [], names: [String: String] = [:],
         originals: [String: OriginalRead] = [:], state: PhotoAccess = .full,
         grantOnRequest: PhotoAccess = .full) {
        self.items = items
        self.names = names
        self.originals = originals
        self.state = state
        self.grantOnRequest = grantOnRequest
    }

    func access() -> PhotoAccess { lock.withLock { state } }

    func requestAccess() async -> PhotoAccess {
        lock.withLock {
            requests += 1
            if state == .notDetermined { state = grantOnRequest }
            return state
        }
    }

    func assets(createdFrom from: Date?, before: Date?,
                wantsName: @Sendable (LibraryAsset) -> Bool,
                progress: @Sendable (Int, Int) -> Void) async throws -> [LibraryAsset] {
        let delay = lock.withLock { () -> Duration? in
            fetches.append((from, before))
            return delays.isEmpty ? nil : delays.removeFirst()
        }
        if slow { try await Task.sleep(for: .seconds(30)) }
        // What is readable when the reading starts, as PhotoKit's fetch result is.
        let items = lock.withLock { self.items }
        if let delay { try await Task.sleep(for: delay) }
        var out: [LibraryAsset] = []
        for (i, a) in items.enumerated() {
            if let from, let c = a.created, c < from { continue }
            if let before, let c = a.created, c >= before { continue }
            var a = a
            if wantsName(a) {
                lock.withLock { namesRead.append(a.id) }
                a.originalName = names[a.id]
            }
            out.append(a)
            progress(i + 1, items.count)
        }
        return out
    }

    func observeChanges(_ onChange: @escaping @Sendable () -> Void) -> AnyObject {
        lock.withLock { self.onChange = onChange }
        return NSObject()
    }

    /// As PhotoKit's change notice.
    func fireChange() { lock.withLock { onChange }?() }

    func set(_ state: PhotoAccess, _ items: [LibraryAsset]) {
        lock.withLock {
            self.state = state
            self.items = items
        }
    }

    func localOriginals(of ids: [String]) async throws -> [String: OriginalRead] {
        lock.withLock { originalsAsked += ids }
        var out: [String: OriginalRead] = [:]
        for id in ids { out[id] = originals[id] ?? .notOnDevice }
        return out
    }
}

/// 2024-03-29 22:30:00 UTC: the morning of the 30th on a clock 11 hours ahead, which the
/// tests use where the date has to move.
private let t0 = Date(timeIntervalSince1970: 1_711_751_400)

private func asset(_ id: String, created: Date? = t0, addedAfter: TimeInterval? = 5,
                   at: (Double, Double)? = (-27.1, -109.4), kind: LibraryAsset.Kind = .photo,
                   shelf: LibraryAsset.Shelf = .userLibrary, screenshot: Bool = false) -> LibraryAsset {
    LibraryAsset(id: "\(id)/L0/001", kind: kind, shelf: shelf, created: created,
                 added: addedAfter.flatMap { a in created.map { $0.addingTimeInterval(a) } },
                 latitude: at?.0, longitude: at?.1, screenshot: screenshot, favorite: false,
                 originalName: nil)
}

private func exif(offset: String?, at created: Date = t0, model: String = "iPhone Test") -> OriginalRead {
    // DateTimeOriginal is the wall clock at `offset`.
    let zone = PhotoKitPolicy.offsetSeconds(offset) ?? 0
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: zone)
    f.dateFormat = "yyyy:MM:dd HH:mm:ss"
    return .read(OriginalMetadata(make: "Apple", model: model, lens: "iPhone Test back camera",
                                  offsetTimeOriginal: offset, dateTimeOriginal: f.string(from: created)))
}

final class PhotoKitPolicyTests: XCTestCase {
    func testTheCameraNameIsImgAndFourDigitsWithTheScoredExtensions() {
        for ok in ["IMG_0001.HEIC", "IMG_1234.heic", "IMG_9999.JPG", "IMG_0042.jpeg", "IMG_1000.DNG"] {
            XCTAssertTrue(PhotoKitPolicy.isCameraName(ok), ok)
        }
        for no in [nil, "", "IMG_123.HEIC", "IMG_12345.HEIC", "IMG_E1234.HEIC", "IMG_1234.PNG",
                   "IMG_1234.MOV", "img_1234.heic", "IMG_12a4.JPG", "IMG_1234", "IMG_1234.HEIC.jpg",
                   "4F1C2A9E-0000-4000-8000-000000000000.jpg",
                   "photo-1_singular_display_fullPicture.heic", "Screenshot 2026-12-08.png"] {
            XCTAssertFalse(PhotoKitPolicy.isCameraName(no), String(describing: no))
        }
    }

    func testAddedWithinTheMinuteMeansFromZeroToJustUnderSixty() {
        XCTAssertTrue(PhotoKitPolicy.needsName(asset("a", addedAfter: 0)))
        XCTAssertTrue(PhotoKitPolicy.needsName(asset("a", addedAfter: 59.9)))
        XCTAssertFalse(PhotoKitPolicy.needsName(asset("a", addedAfter: 60)), "60 s is not within")
        XCTAssertFalse(PhotoKitPolicy.needsName(asset("a", addedAfter: -1)), "added before it was taken")
        XCTAssertFalse(PhotoKitPolicy.needsName(asset("a", addedAfter: nil)), "no addedDate: unknown")
        XCTAssertFalse(PhotoKitPolicy.needsName(asset("a", created: nil)))
        XCTAssertFalse(PhotoKitPolicy.needsName(asset("a", kind: .video)), "videos were not measured")
        XCTAssertFalse(PhotoKitPolicy.needsName(asset("a", shelf: .sharedAlbum)))
        XCTAssertFalse(PhotoKitPolicy.needsName(asset("a", screenshot: true)))
    }

    func testTheOffsetAndTheOriginalsOwnTimeMakeTheClock() {
        XCTAssertEqual(PhotoKitPolicy.offsetSeconds("+11:00"), 39_600)
        XCTAssertEqual(PhotoKitPolicy.offsetSeconds("-05:00"), -18_000)
        XCTAssertEqual(PhotoKitPolicy.offsetSeconds("+05:45"), 20_700)
        for bad in [nil, "", "11:00", "+1100", "+15:00", "-13:00", "+05:60", "Z"] {
            XCTAssertNil(PhotoKitPolicy.offsetSeconds(bad), String(describing: bad))
        }
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0, read: exif(offset: "+11:00")), .recorded(39_600))
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0.addingTimeInterval(0.7), read: exif(offset: "-05:00")),
                       .recorded(-18_000), "the creation date keeps a fraction EXIF does not")
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0, read: exif(offset: nil)), .notRecorded)
        // The date was changed in Photos: the original says another moment.
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0.addingTimeInterval(3600), read: exif(offset: "+11:00")),
                       .notRecorded)
        let noTime = OriginalRead.read(OriginalMetadata(offsetTimeOriginal: "+11:00"))
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0, read: noTime), .notRecorded)
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0, read: .notOnDevice), .notOnDevice)
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0, read: .degraded), .degraded)
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0, read: nil), .notAsked)
        XCTAssertNil(PhotoKitPolicy.clock(created: t0, read: .degraded).zone)
    }

    func testTheMetadataIsReadByImageIOsOwnKeys() throws {
        XCTAssertEqual(kCGImagePropertyTIFFDictionary as String, "{TIFF}")
        XCTAssertEqual(kCGImagePropertyExifDictionary as String, "{Exif}")
        XCTAssertEqual(kCGImagePropertyExifOffsetTimeOriginal as String, "OffsetTimeOriginal")
        XCTAssertEqual(kCGImagePropertyExifDateTimeOriginal as String, "DateTimeOriginal")
        XCTAssertEqual(kCGImagePropertyExifLensModel as String, "LensModel")
        XCTAssertEqual(kCGImagePropertyTIFFModel as String, "Model")
        // A JPEG written with EXIF, read back as the adapter reads an original.
        let data = try jpeg(exif: [kCGImagePropertyExifOffsetTimeOriginal: "+11:00",
                                   kCGImagePropertyExifDateTimeOriginal: "2024:03:30 09:30:00"],
                            tiff: [kCGImagePropertyTIFFModel: "iPhone Test"])
        guard case .read(let m) = PhotoKitLibrary.read(data, info: nil) else {
            return XCTFail("not read")
        }
        XCTAssertEqual(m.offsetTimeOriginal, "+11:00")
        XCTAssertEqual(m.model, "iPhone Test")
        XCTAssertEqual(PhotoKitPolicy.clock(created: t0, read: .read(m)), .recorded(39_600))
        let bare = try jpeg(exif: [:], tiff: [:])
        guard case .read(let none) = PhotoKitLibrary.read(bare, info: nil) else { return XCTFail() }
        XCTAssertNil(none.offsetTimeOriginal)
        XCTAssertEqual(PhotoKitLibrary.read(Data([1, 2, 3]), info: nil), .unreadable)
    }

    /// The original is asked for with the network off; what comes back without it is
    /// "only in iCloud", and a degraded image is never taken for the original.
    func testNothingIsEverDownloaded() throws {
        let o = PhotoKitLibrary.originalOptions()
        XCTAssertFalse(o.isNetworkAccessAllowed)
        XCTAssertNil(o.progressHandler)
        XCTAssertEqual(o.version, .original)
        XCTAssertEqual(PhotoKitLibrary.read(nil, info: [PHImageResultIsInCloudKey: true]), .notOnDevice)
        XCTAssertEqual(PhotoKitLibrary.read(nil, info: nil), .unreadable)
        let data = try jpeg(exif: [kCGImagePropertyExifOffsetTimeOriginal: "+11:00"], tiff: [:])
        XCTAssertEqual(PhotoKitLibrary.read(data, info: [PHImageResultIsDegradedKey: true]), .degraded)
    }

    private func jpeg(exif: [CFString: Any], tiff: [CFString: Any]) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        var props: [CFString: Any] = [:]
        if !exif.isEmpty { props[kCGImagePropertyExifDictionary] = exif }
        if !tiff.isEmpty { props[kCGImagePropertyTIFFDictionary] = tiff }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }
}

final class PhotoKitSourceTests: XCTestCase {
    /// One of each kind the measurements named.
    private func library(state: PhotoAccess = .full) -> FakeLibrary {
        FakeLibrary([
            asset("camera"),                                         // 5 s, IMG_: the owner's
            asset("noclock"),                                        // 5 s, IMG_, no offset
            asset("icloud"),                                         // 5 s, IMG_, original not here
            asset("late", addedAfter: 3600),                         // an hour later: Telegram, an old AirDrop
            asset("whatsapp"),                                       // a UUID name
            asset("video", kind: .video),
            asset("shot", screenshot: true),
            asset("shared", shelf: .sharedAlbum),
            asset("nowhere", at: nil),                               // no location
            asset("nullisland", at: (0, 0)),
            asset("equator", at: (0, 37.07)),
        ], names: ["camera/L0/001": "IMG_0001.HEIC", "noclock/L0/001": "IMG_0002.HEIC",
                   "icloud/L0/001": "IMG_0003.HEIC", "late/L0/001": "IMG_0004.HEIC",
                   "whatsapp/L0/001": "9B1DEB4D-3B7D-4BAD-9BDD-2B0D7B3DCB6D.jpg",
                   "nowhere/L0/001": "IMG_0005.JPG", "nullisland/L0/001": "IMG_0006.JPG",
                   "equator/L0/001": "IMG_0007.JPG", "video/L0/001": "IMG_0008.MOV",
                   "shot/L0/001": "IMG_0009.PNG", "shared/L0/001": "IMG_0010.JPG"],
           originals: ["camera/L0/001": exif(offset: "+11:00"), "noclock/L0/001": exif(offset: nil),
                       "nowhere/L0/001": exif(offset: "+11:00"),
                       "nullisland/L0/001": exif(offset: "+11:00"), "equator/L0/001": .degraded],
           state: state)
    }

    func testOriginsFollowTheArrivalRuleAndEverythingElseIsUnknown() async throws {
        let lib = library()
        let scan = try await PhotoKitSource(library: lib).scan()
        let origin = Dictionary(uniqueKeysWithValues:
            scan.located.map { ($0.id, $0.origin) } + scan.withoutLocation.map { ($0.id, $0.origin) })
        XCTAssertEqual(origin["camera"], .addedWhenTaken)
        XCTAssertEqual(origin["noclock"], .addedWhenTaken, "the clock is apart from the origin")
        XCTAssertEqual(origin["icloud"], .addedWhenTaken)
        XCTAssertEqual(origin["late"], .unknown)
        XCTAssertEqual(origin["whatsapp"], .unknown)
        XCTAssertEqual(origin["video"], .unknown)
        XCTAssertNil(origin["shot"], "screenshots are left out")
        XCTAssertNil(origin["shared"], "shared albums are left out")
        XCTAssertEqual(scan.leftOut, .init(screenshots: 1, sharedAlbums: 1, undated: 0, otherKinds: 0))
        XCTAssertEqual(scan.read, 11)
        // The name is read only where the rest of the rule holds.
        XCTAssertEqual(Set(lib.namesRead), ["camera/L0/001", "noclock/L0/001", "icloud/L0/001",
                                            "whatsapp/L0/001", "nowhere/L0/001",
                                            "nullisland/L0/001", "equator/L0/001"])
        XCTAssertEqual(scan.origins, [.addedWhenTaken: 6, .unknown: 3])
    }

    func testNoOriginalIsOpenedUnlessClocksAreAskedForAndThenOnlyTheOwners() async throws {
        let lib = library()
        let plain = try await PhotoKitSource(library: lib).scan()
        XCTAssertTrue(lib.originalsAsked.isEmpty)
        XCTAssertTrue(plain.located.allSatisfy { $0.zone == nil && $0.clock == .none })
        XCTAssertTrue(plain.located.allSatisfy { !PhotoKitPolicy.supportsPlan($0) })

        let scan = try await PhotoKitSource(library: lib, clockReading: .localOriginals).scan()
        XCTAssertEqual(Set(lib.originalsAsked), ["camera/L0/001", "noclock/L0/001", "icloud/L0/001",
                                                 "nowhere/L0/001", "nullisland/L0/001",
                                                 "equator/L0/001"])
        let byID = Dictionary(uniqueKeysWithValues: scan.located.map { ($0.id, $0) })
        let camera = try XCTUnwrap(byID["camera"])
        XCTAssertEqual(camera.zone, 39_600)
        XCTAssertEqual(camera.date, Day(2024, 3, 30), "the clock where it was taken, not UTC's 29th")
        XCTAssertEqual(camera.camera, "iPhone Test")
        XCTAssertEqual(camera.originalName, "IMG_0001.HEIC")
        XCTAssertNil(byID["noclock"]?.zone)
        XCTAssertNil(byID["icloud"]?.zone, "only iCloud has it: not read, not fetched")
        XCTAssertNil(byID["equator"]?.zone, "degraded: nothing of it used")
        XCTAssertEqual(byID["noclock"]?.date, Day(2024, 3, 29), "no clock: UTC's day")
        XCTAssertEqual(scan.clocks, .init(recorded: 3, notRecorded: 1, notOnDevice: 1, degraded: 1,
                                          unreadable: 0))
        XCTAssertFalse(PhotoKitPolicy.supportsPlan(try XCTUnwrap(byID["noclock"])))
        XCTAssertFalse(PhotoKitPolicy.supportsPlan(try XCTUnwrap(byID["late"])))
        // +11 h at the island's longitude is not a clock of that place (`zone_fits`).
        XCTAssertFalse(PhotoKitPolicy.supportsPlan(camera))
        let fitting = PhotoAsset(id: "x", taken: camera.taken, takenUTC: camera.takenUTC, zone: 39_600,
                                 lat: -33.86, lon: 151.21, origin: .addedWhenTaken)
        XCTAssertTrue(PhotoKitPolicy.supportsPlan(fitting))
    }

    func testAPlaceOfZeroZeroIsNoPlaceButTheEquatorIs() async throws {
        let scan = try await PhotoKitSource(library: library()).scan()
        XCTAssertTrue(scan.located.contains { $0.id == "equator" })
        XCTAssertFalse(scan.located.contains { $0.id == "nullisland" })
        XCTAssertEqual(Set(scan.withoutLocation.map(\.id)), ["nowhere", "nullisland"])
        XCTAssertEqual(scan.located.count, 7)
    }

    func testMayNotReadIsNeverAnEmptyLibraryAndTheSourceDoesNotAsk() async {
        for state in [PhotoAccess.notDetermined, .denied, .restricted] {
            let lib = library(state: state)
            do {
                _ = try await PhotoKitSource(library: lib).assets(in: .everything, origins: nil)
                XCTFail("\(state) read as a library")
            } catch {
                XCTAssertEqual(error.kind, .accessDenied)
            }
            XCTAssertEqual(lib.requests, 0, "only a press asks")
            XCTAssertTrue(lib.fetches.isEmpty)
        }
    }

    func testCoverageSaysLimitedAccessAndWhatTheSourceCanTell() async throws {
        let limited = try await PhotoKitSource(library: library(state: .limited)).describe()
        XCTAssertEqual(limited.coverage.holes, .limitedAccess)
        XCTAssertEqual(limited.coverage.spans, [Day(2024, 3, 29)...Day(2024, 3, 29)])
        XCTAssertEqual(limited.tellsOrigin, .arrivalOnly)
        XCTAssertEqual(limited.localClock, .none)
        XCTAssertFalse(limited.writeEligible, "no clock read: nothing to plan on")
        let clocks = try await PhotoKitSource(library: library(), clockReading: .localOriginals).describe()
        XCTAssertEqual(clocks.coverage.holes, .none)
        XCTAssertEqual(clocks.coverage.spans, [Day(2024, 3, 29)...Day(2024, 3, 30)])
        XCTAssertTrue(clocks.writeEligible && clocks.localClock == .recorded)
        XCTAssertTrue(clocks.excludesScreenshots && clocks.excludesReceived)
    }

    func testWithoutAddedDatesNothingCanBeToldAndNoOriginIsAskedFor() async throws {
        let lib = FakeLibrary([asset("camera", addedAfter: nil)], names: ["camera/L0/001": "IMG_0001.HEIC"])
        lib.knowsArrival = false
        let source = PhotoKitSource(library: lib, clockReading: .localOriginals)
        let d = try await source.describe()
        XCTAssertEqual(d.tellsOrigin, .none)
        XCTAssertFalse(d.writeEligible)
        do {
            _ = try await source.assets(in: .everything, origins: [.addedWhenTaken])
            XCTFail("an origin it cannot tell read as an empty library")
        } catch {
            XCTAssertEqual(error.kind, .refused)
        }
        let unknown = try await source.assets(in: .everything, origins: [.unknown])
        XCTAssertEqual(unknown.count, 1)
    }

    func testTheWindowIsCutInThePhotosOwnDays() async throws {
        let lib = library()
        let source = PhotoKitSource(library: lib, clockReading: .localOriginals)
        let on30 = try await source.assets(in: PhotoWindow(since: Day(2024, 3, 30), until: Day(2024, 3, 30)),
                                           origins: [.addedWhenTaken])
        XCTAssertEqual(on30.map(\.id), ["camera"], "22:30 UTC on the 29th was the 30th there")
        let on29 = try await source.assets(in: PhotoWindow(since: Day(2024, 3, 29), until: Day(2024, 3, 29)),
                                           origins: nil)
        XCTAssertFalse(on29.contains { $0.id == "camera" })
        XCTAssertTrue(on29.contains { $0.id == "noclock" })
        // For the 29th PhotoKit is asked from the 27th to the end of the 31st, for the zones.
        let (from, before) = try XCTUnwrap(lib.fetches.last)
        XCTAssertEqual(from, Date(timeIntervalSince1970: Double(Day(2024, 3, 27).daysSince1970) * 86_400))
        XCTAssertEqual(before, Date(timeIntervalSince1970: Double(Day(2024, 4, 1).daysSince1970) * 86_400))
        let points = try await source.points(in: .everything, origins: [.addedWhenTaken])
        XCTAssertEqual(points.reduce(0) { $0 + $1.count }, 4, "the ones with a place")
    }
}

final class PhotoDotsTests: XCTestCase {
    private func photo(_ id: String, _ lat: Double, _ lon: Double, day: Int, _ origin: Origin) -> PhotoAsset {
        let utc = t0.timeIntervalSince1970 + Double(day * 86_400)
        return PhotoAsset(id: id, taken: Moment(unixSeconds: utc), takenUTC: Moment(unixSeconds: utc),
                          zone: nil, lat: lat, lon: lon, origin: origin)
    }

    func testOneDotPerRoundedPlaceAndKindOverAllDays() throws {
        let dots = PhotoDots.dots([
            photo("1", -27.10012, -109.40021, day: 0, .addedWhenTaken),
            photo("2", -27.10031, -109.39988, day: 3, .addedWhenTaken),
            photo("3", -27.1001, -109.4002, day: 0, .unknown),
            photo("4", -27.15, -109.35, day: 1, .addedWhenTaken),
        ])
        XCTAssertEqual(dots, [
            PhotoDot(lat: -27.15, lon: -109.35, count: 1, established: true),
            PhotoDot(lat: -27.1, lon: -109.4, count: 2, established: true),
            PhotoDot(lat: -27.1, lon: -109.4, count: 1, established: false),
        ])
    }

    func testTheGeoJSONHoldsOnlyPointsAndCountsNeverARegion() throws {
        let built = PhotoDots.build([
            photo("1", -27.1, -109.4, day: 0, .addedWhenTaken),
            photo("2", -27.1, -109.4, day: 0, .unknown),
            photo("3", -27.12, -109.41, day: 0, .unknown),
        ], version: 7)
        XCTAssertEqual(built.version, 7)
        for (data, n) in [(built.established, 1), (built.unknown, 2)] {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let features = try XCTUnwrap(json["features"] as? [[String: Any]])
            XCTAssertEqual(features.count, n)
            for f in features {
                let g = try XCTUnwrap(f["geometry"] as? [String: Any])
                XCTAssertEqual(g["type"] as? String, "Point")
                XCTAssertEqual(Set((f["properties"] as? [String: Any] ?? [:]).keys), ["photos"])
            }
        }
        let empty = try XCTUnwrap(JSONSerialization.jsonObject(with: PhotoDots.geoJSON([])) as? [String: Any])
        XCTAssertEqual((empty["features"] as? [Any])?.count, 0)
    }
}

@MainActor
final class PhotoLayerModelTests: XCTestCase {
    private func lib(_ state: PhotoAccess, grant: PhotoAccess = .full) -> FakeLibrary {
        FakeLibrary([asset("camera"), asset("late", addedAfter: 3600), asset("nowhere", at: nil)],
                    names: ["camera/L0/001": "IMG_0001.HEIC", "nowhere/L0/001": "IMG_0002.HEIC"],
                    state: state, grantOnRequest: grant)
    }

    private func settle(_ m: PhotoLayerModel) async {
        for _ in 0..<200 where m.isReading { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testNothingIsAskedAtLaunchAndTheSwitchAsksOnce() async {
        let l = lib(.notDetermined)
        let m = PhotoLayerModel(library: l)
        XCTAssertEqual(l.requests, 0)
        XCTAssertNil(m.mapDots)
        await m.setShown(true)
        XCTAssertEqual(l.requests, 1)
        await settle(m)
        XCTAssertEqual(m.reading, .done)
        XCTAssertEqual(m.summary?.read, 3)
        XCTAssertEqual(m.summary?.located, 2)
        XCTAssertEqual(m.summary?.established, 2)
        XCTAssertEqual(m.summary?.unknown, 1)
        XCTAssertEqual(m.mapDots?.dots.count, 2)
        await m.setShown(false)
        XCTAssertNil(m.mapDots, "hidden, though still read")
        XCTAssertNotNil(m.dots)
        await m.setShown(true)
        XCTAssertEqual(l.requests, 1)
    }

    func testDeniedShowsNoLayerAndSaysSo() async {
        let l = lib(.notDetermined, grant: .denied)
        let m = PhotoLayerModel(library: l)
        await m.setShown(true)
        XCTAssertFalse(m.shown)
        XCTAssertTrue(m.cardShown)
        XCTAssertEqual(m.access, .denied)
        XCTAssertNil(m.mapDots)
        XCTAssertTrue(l.fetches.isEmpty)
    }

    func testAccessTakenAwayInSettingsDropsTheDots() async {
        let l = lib(.full)
        let m = PhotoLayerModel(library: l)
        await m.setShown(true)
        await settle(m)
        XCTAssertNotNil(m.mapDots)
        l.state = .denied
        m.refreshAccess()
        XCTAssertNil(m.mapDots)
        XCTAssertNil(m.summary)
        XCTAssertFalse(m.shown)
    }

    func testACancelledReadingDrawsNothingAsIfItWereTheLibrary() async {
        let l = lib(.limited)
        l.slow = true
        let m = PhotoLayerModel(library: l)
        await m.setShown(true)
        XCTAssertTrue(m.isReading)
        m.cancel()
        XCTAssertEqual(m.reading, .cancelled)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(m.reading, .cancelled)
        XCTAssertNil(m.mapDots)
        XCTAssertNil(m.summary)
    }
}

/// The photos the app may read can change under it; nothing read before may stay drawn.
@MainActor
final class PhotoAccessChangeTests: XCTestCase {
    private let names = ["a/L0/001": "IMG_0001.HEIC", "b/L0/001": "IMG_0002.HEIC",
                         "c/L0/001": "IMG_0003.HEIC"]
    private var all: [LibraryAsset] { [asset("a"), asset("b", at: (-27.2, -109.3)), asset("c", at: (-27.3, -109.2))] }
    private var some: [LibraryAsset] { [asset("a")] }

    private func settle(_ m: PhotoLayerModel) async {
        for _ in 0..<300 {
            if !m.isReading { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func reading(_ state: PhotoAccess, _ items: [LibraryAsset]) async -> (FakeLibrary, PhotoLayerModel) {
        let l = FakeLibrary(items, names: names, state: state)
        let m = PhotoLayerModel(library: l)
        await m.setShown(true)
        await settle(m)
        return (l, m)
    }

    func testFullThenLimitedDropsEverythingAndReadsOnlyTheSelection() async {
        let (l, m) = await reading(.full, all)
        XCTAssertEqual(m.summary?.read, 3)
        l.set(.limited, some)
        m.refreshAccess()
        XCTAssertNil(m.mapDots, "the old dots go at once")
        XCTAssertNil(m.summary)
        await settle(m)
        XCTAssertEqual(m.access, .limited)
        XCTAssertEqual(m.summary?.read, 1)
        XCTAssertEqual(m.mapDots?.dots.count, 1)
        XCTAssertTrue(m.shown)
    }

    func testANarrowerSelectionIsReadAgainOnTheChangeNotice() async {
        let (l, m) = await reading(.limited, all)
        XCTAssertEqual(m.summary?.read, 3)
        l.set(.limited, some)
        l.fireChange()
        for _ in 0..<100 where m.summary?.read != 1 { try? await Task.sleep(for: .milliseconds(10)) }
        await settle(m)
        XCTAssertEqual(m.summary?.read, 1)
        XCTAssertEqual(m.mapDots?.dots.count, 1)
    }

    /// A change made in Settings while away changes no access level, and the SDK does not
    /// promise a notice for it: a return to the foreground under limited access reads again.
    func testALimitedSelectionIsReadAgainOnReturningToTheForeground() async {
        let (l, m) = await reading(.limited, all)
        l.set(.limited, some)
        m.refreshAccess()
        XCTAssertNil(m.mapDots)
        await settle(m)
        XCTAssertEqual(m.summary?.read, 1)
    }

    func testLimitedThenFullReadsTheWholeLibrary() async {
        let (l, m) = await reading(.limited, some)
        XCTAssertEqual(m.summary?.read, 1)
        l.set(.full, all)
        m.refreshAccess()
        await settle(m)
        XCTAssertEqual(m.access, .full)
        XCTAssertEqual(m.summary?.read, 3)
    }

    func testWithFullAccessALibraryChangeKeepsTheReading() async {
        let (l, m) = await reading(.full, all)
        let before = m.mapDots
        l.fireChange()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(m.mapDots, before)
        XCTAssertEqual(l.fetches.count, 1)
    }

    func testAReadingThatFinishesAfterAccessNarrowedDrawsNothingOfIt() async {
        let l = FakeLibrary(all, names: names, state: .full)
        l.delays = [.milliseconds(300)]
        let m = PhotoLayerModel(library: l)
        await m.setShown(true)
        XCTAssertTrue(m.isReading)
        // Narrowed in Settings while it reads; the model has not been told yet.
        try? await Task.sleep(for: .milliseconds(50))
        l.set(.limited, some)
        for _ in 0..<100 where m.isReading || m.summary == nil {
            XCTAssertNotEqual(m.summary?.read, 3, "the full reading was drawn")
            try? await Task.sleep(for: .milliseconds(10))
        }
        await settle(m)
        XCTAssertEqual(m.access, .limited)
        XCTAssertEqual(m.summary?.read, 1)
        XCTAssertEqual(m.mapDots?.dots.count, 1)
    }

    func testANoticeDuringAReadingDiscardsIt() async {
        let l = FakeLibrary(all, names: names, state: .limited)
        l.delays = [.milliseconds(300)]
        let m = PhotoLayerModel(library: l)
        await m.setShown(true)
        try? await Task.sleep(for: .milliseconds(50))
        l.set(.limited, some)
        l.fireChange()
        for _ in 0..<100 where m.isReading || m.summary == nil {
            XCTAssertNotEqual(m.summary?.read, 3)
            try? await Task.sleep(for: .milliseconds(10))
        }
        await settle(m)
        XCTAssertEqual(m.summary?.read, 1)
    }

    func testAccessTakenAwayLeavesNothingAndDoesNotRead() async {
        let (l, m) = await reading(.limited, all)
        l.set(.denied, [])
        m.refreshAccess()
        XCTAssertNil(m.mapDots)
        XCTAssertNil(m.summary)
        XCTAssertFalse(m.shown)
        XCTAssertEqual(l.fetches.count, 1)
    }
}

/// `requestImageDataAndOrientation` is answered once, whatever PhotoKit does.
final class OriginalRequestTests: XCTestCase {
    private final class Cancelled: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [PHImageRequestID] = []
        func add(_ id: PHImageRequestID) { lock.withLock { ids.append(id) } }
        var all: [PHImageRequestID] { lock.withLock { ids } }
    }

    private static func run(grace: Duration = .milliseconds(50), limit: Duration = .milliseconds(200),
                     _ cancelled: Cancelled = Cancelled(),
                     _ answers: @escaping @Sendable (@escaping OriginalRequest.Handler) -> Void) async -> OriginalRead {
        await OriginalRequest.run(start: { handler in answers(handler); return 7 },
                                  cancel: { cancelled.add($0) }, grace: grace, limit: limit)
    }

    func testASecondAnswerIsIgnored() async {
        let got = await Self.run { h in
            DispatchQueue.main.async {
                h(nil, [PHImageResultIsInCloudKey: true])
                h(nil, nil)
                h(nil, [PHImageResultIsDegradedKey: true])
            }
        }
        XCTAssertEqual(got, .notOnDevice)
    }

    func testAnAnswerGivenBeforeTheRequestReturnsIsTaken() async {
        let got = await Self.run { h in h(nil, [PHImageResultIsInCloudKey: true]); h(nil, nil) }
        XCTAssertEqual(got, .notOnDevice)
    }

    func testADegradedAnswerWaitsForTheFinalOne() async {
        let got = await Self.run { h in
            DispatchQueue.main.async { h(Data([1]), [PHImageResultIsDegradedKey: true]) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { h(nil, [PHImageResultIsInCloudKey: true]) }
        }
        XCTAssertEqual(got, .notOnDevice)
    }

    func testADegradedAnswerAloneIsDegradedAndTheRequestIsCancelled() async {
        let cancelled = Cancelled()
        let got = await Self.run(cancelled) { h in
            DispatchQueue.main.async { h(Data([1]), [PHImageResultIsDegradedKey: true]) }
        }
        XCTAssertEqual(got, .degraded)
        XCTAssertEqual(cancelled.all, [7])
    }

    func testNoAnswerDoesNotHangAndTheRequestIsCancelled() async {
        let cancelled = Cancelled()
        let got = await Self.run(cancelled) { _ in }
        XCTAssertEqual(got, .unreadable)
        XCTAssertEqual(cancelled.all, [7])
    }

    func testACancelledTaskCancelsTheRequest() async {
        let cancelled = Cancelled()
        let task = Task { await Self.run(grace: .seconds(30), limit: .seconds(30), cancelled) { _ in } }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let got = await task.value
        XCTAssertEqual(got, .unreadable)
        XCTAssertEqual(cancelled.all, [7])
    }

    func testATaskCancelledBeforeItStartsNeverHangs() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await Self.run(grace: .seconds(30), limit: .seconds(30)) { _ in }
        }
        let got = await task.value
        XCTAssertEqual(got, .unreadable)
    }
}

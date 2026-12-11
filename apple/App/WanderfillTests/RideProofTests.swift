import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Wanderfill

/// A made-up JPEG, written with ImageIO, carrying only the metadata asked for.
func rideProofJPEG(time: String? = nil, zone: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                   comment: String? = nil, width: Int = 64, height: Int = 48) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.4, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = context.makeImage()!
    var exif: [CFString: Any] = [:]
    if let time { exif[kCGImagePropertyExifDateTimeOriginal] = time }
    if let zone { exif[kCGImagePropertyExifOffsetTimeOriginal] = zone }
    if let comment { exif[kCGImagePropertyExifUserComment] = comment }
    var properties: [CFString: Any] = [kCGImagePropertyExifDictionary: exif]
    if let latitude, let longitude {
        properties[kCGImagePropertyGPSDictionary] = [
            kCGImagePropertyGPSLatitude: abs(latitude), kCGImagePropertyGPSLatitudeRef: latitude < 0 ? "S" : "N",
            kCGImagePropertyGPSLongitude: abs(longitude), kCGImagePropertyGPSLongitudeRef: longitude < 0 ? "W" : "E",
        ] as [CFString: Any]
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(destination))
    return data as Data
}

private let pin = RideCoordinate(latitude: -27.1, longitude: -109.4)
private func place(_ id: String, label: Bool = false) -> RidePlace {
    RidePlace(id: id, name: id, notes: "Test notes", style: label ? "label" : "", coordinate: pin, order: 1)
}

@MainActor final class RideProofTests: XCTestCase {
    private var directory: URL!
    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ride-proof-\(UUID().uuidString)")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    func testMetadataWithLocationTimeAndZone() throws {
        let data = rideProofJPEG(time: "2026:12:10 14:02:05", zone: "-05:00", latitude: -27.1003, longitude: -109.4)
        let metadata = try XCTUnwrap(RideProofMetadata.read(data))
        XCTAssertEqual(metadata.localTime, "2026-12-10T14:02:05")
        XCTAssertEqual(metadata.zone, "-05:00")
        XCTAssertEqual(try XCTUnwrap(metadata.latitude), -27.1003, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(metadata.longitude), -109.4, accuracy: 1e-6)
        XCTAssertFalse(metadata.isScreenshot)
        let photo = RideProofPhoto(assetID: nil, metadata: metadata, attached: Date())
        // 14:02 at UTC-5 is 19:02 UTC, whatever zone the phone is in.
        XCTAssertEqual(photo.captured, ISO8601DateFormatter().date(from: "2026-12-10T19:02:05Z"))
        XCTAssertEqual(photo.facts(pin: pin), "Taken 10 Dec 14:02 UTC-05:00 · 33\u{00A0}m from the pin")
    }
    func testMetadataWithoutLocationOrZone() throws {
        let metadata = try XCTUnwrap(RideProofMetadata.read(rideProofJPEG(time: "2026:12:10 09:15:00")))
        XCTAssertEqual(metadata.localTime, "2026-12-10T09:15:00")
        XCTAssertNil(metadata.zone)
        XCTAssertNil(metadata.latitude)
        let photo = RideProofPhoto(assetID: "A", metadata: metadata, attached: Date())
        XCTAssertFalse(photo.hasLocation)
        XCTAssertNil(photo.captured, "no offset in the file: the moment is not guessed from the phone's zone")
        XCTAssertEqual(photo.facts(pin: pin), "Taken 10 Dec 09:15 · no location in this picture")
    }
    func testNoCaptureTimeAndScreenshotAreDescribedNotRefused() throws {
        let metadata = try XCTUnwrap(RideProofMetadata.read(rideProofJPEG(comment: "Screenshot")))
        XCTAssertNil(metadata.localTime)
        XCTAssertTrue(metadata.isScreenshot)
        let photo = RideProofPhoto(assetID: nil, metadata: metadata, attached: Date())
        XCTAssertEqual(photo.facts(pin: pin), "A screenshot · no capture time in this picture · no location in this picture")
        XCTAssertNil(RideProofMetadata.read(Data("not a picture".utf8)))
    }
    func testDistanceFactsAreStatedNotJudged() {
        XCTAssertEqual(RideProofPhoto.distanceText(40.4), "40\u{00A0}m")
        XCTAssertEqual(RideProofPhoto.distanceText(999.4), "999\u{00A0}m")
        XCTAssertEqual(RideProofPhoto.distanceText(3_140), "3.1\u{00A0}km")
        XCTAssertEqual(RideProofPhoto.distanceText(312_400), "312\u{00A0}km")
        var far = RideProofMetadata(); far.latitude = -27.1; far.longitude = -109.3683
        let photo = RideProofPhoto(assetID: nil, metadata: far, attached: Date())
        XCTAssertEqual(photo.facts(pin: pin), "No capture time in this picture · 3.1\u{00A0}km from the pin")
    }
    func testBadZoneIsDropped() throws {
        let metadata = try XCTUnwrap(RideProofMetadata.read(rideProofJPEG(time: "2026:12:10 09:15:00", zone: "garbage")))
        XCTAssertNil(metadata.zone)
        XCTAssertEqual(RideProofMetadata.offsetSeconds("+05:30"), 19_800)
        XCTAssertNil(RideProofMetadata.offsetSeconds("+5:30"))
    }

    func testStoreRoundTripSurvivesRelaunch() throws {
        let store = RideProofStore(directory: directory)
        XCTAssertTrue(store.attach(rideProofJPEG(time: "2026:12:10 14:02:05", latitude: -27.1, longitude: -109.4),
                                   assetID: "asset-1", to: "nm:68:101"))
        XCTAssertFalse(store.attach(rideProofJPEG(), assetID: "asset-1", to: "nm:68:101"), "the same picture twice")
        store.setConditions(true, for: "nm:68:101")
        let photo = try XCTUnwrap(store.proof("nm:68:101").photos.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(photo).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("ride-proofs.json").path))

        let reopened = RideProofStore(directory: directory)
        XCTAssertEqual(reopened.file, store.file)
        XCTAssertEqual(reopened.proof("nm:68:101").photos.first?.assetID, "asset-1")
        XCTAssertTrue(reopened.proof("nm:68:101").conditionsDone)
        XCTAssertNotNil(reopened.proof("nm:68:101").conditionsAt)
        XCTAssertEqual(reopened.proof("nm:68:101").status, .ready)

        reopened.remove(photoID: photo.id, from: "nm:68:101")
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.thumbnailURL(photo).path))
        XCTAssertEqual(RideProofStore(directory: directory).proof("nm:68:101").status, .partial)
    }
    func testAsyncAttachReadsEveryPicture() async {
        let store = RideProofStore(directory: directory)
        await store.attach([(rideProofJPEG(time: "2026:12:10 14:02:05"), "a"), (rideProofJPEG(), nil),
                            (Data("broken".utf8), "c")], to: "p")
        XCTAssertEqual(store.proof("p").photos.map(\.assetID), ["a", nil])
        XCTAssertNotNil(store.error)
        XCTAssertTrue(store.attaching.isEmpty)
    }
    func testFileWithMissingFieldsIsStillRead() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = #"{"places":{"nm:68:101":{"photos":[{"id":"x","localTime":"2026-12-10T14:02:05"}]},"kml:abc":{"conditionsDone":true}},"future":1}"#
        try Data(old.utf8).write(to: directory.appendingPathComponent("ride-proofs.json"))
        let store = RideProofStore(directory: directory)
        XCTAssertNil(store.error)
        let photo = try XCTUnwrap(store.proof("nm:68:101").photos.first)
        XCTAssertEqual(photo.id, "x")
        XCTAssertNil(photo.assetID)
        XCTAssertFalse(photo.hasLocation)
        XCTAssertFalse(photo.isScreenshot)
        XCTAssertFalse(store.proof("nm:68:101").conditionsDone)
        XCTAssertEqual(store.proof("kml:abc").status, .partial)
        XCTAssertEqual(try JSONDecoder().decode(RideProofFile.self, from: Data("{}".utf8)), RideProofFile())
    }
    func testProofReadyPerPlaceAndPerStop() {
        var file = RideProofFile()
        let a = place("a"), b = place("b"), label = place("label", label: true)
        let stop = RideStop(id: "a+b+label", order: 1, places: [a, b, label])
        XCTAssertEqual(file.status(of: stop), .none)
        var photo = RidePlaceProof(); photo.photos = [RideProofPhoto(assetID: nil, metadata: RideProofMetadata(), attached: Date())]
        var ticked = RidePlaceProof(); ticked.conditionsDone = true
        var both = photo; both.conditionsDone = true
        XCTAssertEqual(photo.status, .partial)
        XCTAssertEqual(ticked.status, .partial)
        XCTAssertEqual(both.status, .ready)
        file.places["a"] = both
        XCTAssertEqual(file.status(of: a), .ready)
        XCTAssertEqual(file.status(of: stop), .partial, "b has nothing yet")
        file.places["b"] = both
        XCTAssertEqual(file.status(of: stop), .ready, "a label asks for no proof")
        XCTAssertEqual(file.status(of: RideStop(id: "label", order: 2, places: [label])), .none)
    }
    func testPlaceThatLeavesThePlanKeepsItsPictures() throws {
        let store = RideProofStore(directory: directory)
        store.attach(rideProofJPEG(), assetID: "gone", to: "nm:1:1")
        store.attach(rideProofJPEG(), assetID: "kept", to: "nm:2:2")
        // A revised import without nm:1:1: the file is keyed by place, and nothing prunes it.
        let stop = RideStop(id: "nm:2:2", order: 1, places: [place("nm:2:2")])
        XCTAssertEqual(store.file.status(of: stop), .partial)
        store.setConditions(true, for: "nm:2:2")
        let reopened = RideProofStore(directory: directory)
        XCTAssertEqual(reopened.proof("nm:1:1").photos.map(\.assetID), ["gone"])
        XCTAssertEqual(reopened.file.status(of: stop), .ready)
    }
    func testProofNeverChangesTripProgress() throws {
        let model = RideModel(directory: directory)
        model.load()
        try model.prepareImport(Data("""
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>T</name>
        <Placemark><name>A</name><description>Test (серия 68), id 101
        остановка 1 из 1</description><Point><coordinates>-109.4,-27.1,0</coordinates></Point></Placemark>
        </Document></kml>
        """.utf8))
        model.confirmImport()
        let stop = try XCTUnwrap(model.stops.first)
        let store = RideProofStore.shared(for: model.directory)
        store.attach(rideProofJPEG(latitude: -27.1, longitude: -109.4), assetID: "x", to: stop.places[0].id)
        store.setConditions(true, for: stop.places[0].id)
        XCTAssertEqual(store.file.status(of: stop), .ready)
        XCTAssertEqual(model.progress(stop), .pending)
        model.setProgress(.done, for: stop)
        store.setConditions(false, for: stop.places[0].id)
        XCTAssertEqual(model.progress(stop), .done)
        XCTAssertTrue(RideProofStore.shared(for: model.directory) === store)
    }
}

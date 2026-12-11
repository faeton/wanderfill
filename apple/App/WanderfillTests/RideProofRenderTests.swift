import SwiftUI
import XCTest
@testable import Wanderfill

/// Renders a proof row at the Duo's folded width (382 pt) and at the default and largest
/// text sizes, checks it fits that width, and attaches the pictures for a person to look at.
@MainActor final class RideProofRenderTests: XCTestCase {
    func testRowsFitTheFoldedDuoAtDefaultAndLargestText() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ride-proof-render-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = RideProofStore(directory: directory)
        store.attach(rideProofJPEG(time: "2026:12:10 14:02:05", zone: "-05:00", latitude: -27.1003, longitude: -109.4,
                                   width: 400, height: 300), assetID: "a", to: "p")
        store.attach(rideProofJPEG(comment: "Screenshot", width: 300, height: 600), assetID: "b", to: "p")
        let place = RidePlace(id: "p", name: "Test stop", notes: "Ticket at the gate", style: "",
                              coordinate: RideCoordinate(latitude: -27.1, longitude: -109.4), order: 1)
        for (name, size) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
            let view = VStack(alignment: .leading, spacing: 12) {
                ForEach(store.proof("p").photos) { RideProofRow(store: store, place: place, photo: $0) }
            }
            .padding(16).frame(width: 382).background(Color.white).dynamicTypeSize(size)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            let image = try XCTUnwrap(renderer.uiImage, name)
            XCTAssertEqual(image.size.width, 382, accuracy: 1, "\(name): nothing widens the row past 382 pt")
            XCTAssertGreaterThan(image.size.height, size.isAccessibilitySize ? 300 : 150, name)
            let attachment = XCTAttachment(image: image)
            attachment.name = "Proof rows at 382 pt, \(name) text"; attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}

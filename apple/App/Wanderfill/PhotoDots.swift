// The photo layer of the Explore map (sections 10.3 and 11.2): where the owner's photos
// were taken, as dots, built on the device and never uploaded.
//
// A dot says "a photo was taken here" and nothing more. It never fills or outlines a
// region, never marks one visited, and suggests no claim (AGENTS.md section 0, rules 1 and
// 7): having a photo somewhere is not a visit. The two kinds are drawn apart:
// - filled, in river: `addedWhenTaken` photos (section 9.3's rule);
// - smaller, in grey: `unknown`, whose owner cannot be told on a phone. Not a hollow ring:
//   that is how a series object not ticked is drawn.
// Screenshots and shared-album photos are not on the map at all (`PhotoKitScan.leftOut`).
import Foundation
import MapLibre
import UIKit
import WanderReview

/// One dot: a coordinate rounded to three decimals (about 100 m), and how many photos are
/// there, over all days.
struct PhotoDot: Sendable, Hashable {
    let lat: Double
    let lon: Double
    let count: Int
    /// `Origin.established`: drawn in river. Otherwise smaller, in grey.
    let established: Bool
}

/// The layer's data, made off the main thread from one reading.
struct PhotoDots: Sendable, Equatable {
    /// Changes with every reading, so the map replaces its sources once per reading.
    let version: Int
    let dots: [PhotoDot]
    /// GeoJSON feature collections, one per style.
    let established: Data
    let unknown: Data

    static func == (a: PhotoDots, b: PhotoDots) -> Bool { a.version == b.version }

    /// One dot per rounded coordinate and kind, by `PhotoPoint.aggregate` (a source with no
    /// query of its own) and then over the days: the map does not show days.
    static func dots(_ located: [PhotoAsset]) -> [PhotoDot] {
        var out: [PhotoDot] = []
        for established in [true, false] {
            let group = located.filter { Origin.established.contains($0.origin) == established }
            var counts: [CoordKey: Int] = [:]
            for p in PhotoPoint.aggregate(group) {
                counts[CoordKey(lat: p.lat, lon: p.lon), default: 0] += p.count
            }
            out += counts.map { PhotoDot(lat: $0.key.lat, lon: $0.key.lon, count: $0.value,
                                         established: established) }
                .sorted { ($0.lat, $0.lon) < ($1.lat, $1.lon) }
        }
        return out
    }

    static func build(_ located: [PhotoAsset], version: Int) -> PhotoDots {
        let all = dots(located)
        return PhotoDots(version: version, dots: all,
                         established: geoJSON(all.filter(\.established)),
                         unknown: geoJSON(all.filter { !$0.established }))
    }

    static func geoJSON(_ dots: [PhotoDot]) -> Data {
        var s = #"{"type":"FeatureCollection","features":["#
        s.reserveCapacity(dots.count * 96 + 64)
        for (i, d) in dots.enumerated() {
            if i > 0 { s += "," }
            s += #"{"type":"Feature","geometry":{"type":"Point","coordinates":["#
            s += "\(d.lon),\(d.lat)]},\"properties\":{\"photos\":\(d.count)}}"
        }
        s += "]}"
        return Data(s.utf8)
    }
}

/// The map's side: two sources and their layers, added once per style and
/// filled per reading.
@MainActor
enum PhotoDotsLayer {
    static let ownSource = "wf-photos-own"
    static let unknownSource = "wf-photos-unknown"
    static let layers = ["wf-photos-unknown-dot", "wf-photos-own-dot"]

    /// Above the regions, below the series objects: added before them.
    static func install(_ style: MLNStyle) {
        let river = Brand.onMap(Brand.river), sheet = Brand.onMap(Brand.sheet)
        let grey = Brand.onMap(Brand.muted)
        for (id, established) in [(unknownSource, false), (ownSource, true)] {
            // Not clustered: on iOS 27 a clustered source drew no group at all (no circle,
            // whatever its style, 2026-12-11). The dots are already one per 100 m, and a
            // circle layer draws tens of thousands of them without strain.
            let source = MLNShapeSource(identifier: id, shape: nil, options: nil)
            style.addSource(source)
            let name = established ? "own" : "unknown"
            let dot = MLNCircleStyleLayer(identifier: "wf-photos-\(name)-dot", source: source)
            if established {
                dot.circleRadius = NSExpression(forConstantValue: 5)
                dot.circleColor = NSExpression(forConstantValue: river)
                dot.circleStrokeColor = NSExpression(forConstantValue: sheet)
                dot.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            } else {
                // Grey and smaller, so the owner's read first; filled, unlike a series object.
                dot.circleRadius = NSExpression(forConstantValue: 3.5)
                dot.circleColor = NSExpression(forConstantValue: grey)
                dot.circleStrokeColor = NSExpression(forConstantValue: sheet)
                dot.circleStrokeWidth = NSExpression(forConstantValue: 1)
            }
            for l in [dot] {
                l.isVisible = false
                if let below = style.layer(withIdentifier: "nm-series-open") {
                    style.insertLayer(l, below: below)
                } else {
                    style.addLayer(l)
                }
            }
        }
    }

    /// Shows `dots`, or hides the layer when nil. `shown` is the version on the map now
    /// (nil: hidden), so the sources are filled once per reading.
    static func update(_ map: MLNMapView, _ dots: PhotoDots?, shown: inout Int?) -> Void {
        guard let style = map.style,
              let own = style.source(withIdentifier: ownSource) as? MLNShapeSource,
              let unknown = style.source(withIdentifier: unknownSource) as? MLNShapeSource
        else { return }
        if shown == dots?.version { return }
        if let dots {
            own.shape = try? MLNShape(data: dots.established, encoding: String.Encoding.utf8.rawValue)
            unknown.shape = try? MLNShape(data: dots.unknown, encoding: String.Encoding.utf8.rawValue)
        }
        for id in layers { style.layer(withIdentifier: id)?.isVisible = dots != nil }
        shown = dots?.version
    }
}

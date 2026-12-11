// The photo layer of the Explore map (sections 10.3 and 11.2): where the owner's photos
// were taken, as dots, built on the device and never uploaded.
//
// A dot says "a photo was taken here" and nothing more. It never fills or outlines a
// region, never marks one visited, and suggests no claim (AGENTS.md section 0, rules 1 and
// 7): having a photo somewhere is not a visit. The two kinds are drawn apart:
// - filled, in river: `addedWhenTaken` photos (section 9.3's rule);
// - a hollow grey ring: `unknown`, whose owner cannot be told on a phone.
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
    /// `Origin.established`: drawn filled. Otherwise a ring.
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

/// The map's side: two clustered sources and their layers, added once per style and
/// filled per reading.
@MainActor
enum PhotoDotsLayer {
    static let ownSource = "wf-photos-own"
    static let unknownSource = "wf-photos-unknown"
    static let layers = ["wf-photos-unknown-cluster", "wf-photos-unknown-count",
                         "wf-photos-unknown-dot", "wf-photos-own-cluster",
                         "wf-photos-own-count", "wf-photos-own-dot"]

    /// Above the regions, below the series objects: added before them.
    static func install(_ style: MLNStyle) {
        let river = Brand.onMap(Brand.river), sheet = Brand.onMap(Brand.sheet)
        let grey = Brand.onMap(Brand.muted)
        for (id, established) in [(unknownSource, false), (ownSource, true)] {
            let source = MLNShapeSource(identifier: id, shape: nil, options: [
                .clustered: true,
                .clusterRadius: 44,
                .maximumZoomLevelForClustering: 13,
                .clusterProperties: [
                    "photos": [NSExpression(format: "sum:({$featureAccumulated, photos})"),
                               NSExpression(forKeyPath: "photos")],
                ],
            ])
            style.addSource(source)
            let name = established ? "own" : "unknown"
            let cluster = MLNCircleStyleLayer(identifier: "wf-photos-\(name)-cluster", source: source)
            cluster.predicate = NSPredicate(format: "cluster == YES")
            cluster.circleRadius = NSExpression(
                format: "mgl_step:from:stops:(photos, 11, %@)", [10: 14, 100: 17, 1000: 21])
            let count = MLNSymbolStyleLayer(identifier: "wf-photos-\(name)-count", source: source)
            count.predicate = NSPredicate(format: "cluster == YES")
            count.text = NSExpression(format: "CAST(photos, 'NSString')")
            count.textFontNames = NSExpression(forConstantValue: ["Noto Sans Bold"])
            count.textFontSize = NSExpression(forConstantValue: 10.5)
            count.textAllowsOverlap = NSExpression(forConstantValue: true)
            count.textIgnoresPlacement = NSExpression(forConstantValue: true)
            let dot = MLNCircleStyleLayer(identifier: "wf-photos-\(name)-dot", source: source)
            dot.predicate = NSPredicate(format: "cluster != YES")
            dot.circleRadius = NSExpression(forConstantValue: 5)
            if established {
                cluster.circleColor = NSExpression(forConstantValue: river)
                cluster.circleStrokeColor = NSExpression(forConstantValue: sheet)
                cluster.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
                count.textColor = NSExpression(forConstantValue: sheet)
                dot.circleColor = NSExpression(forConstantValue: river)
                dot.circleStrokeColor = NSExpression(forConstantValue: sheet)
                dot.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            } else {
                // Hollow: a ring with the map showing through.
                cluster.circleColor = NSExpression(forConstantValue: sheet.withAlphaComponent(0.55))
                cluster.circleStrokeColor = NSExpression(forConstantValue: grey)
                cluster.circleStrokeWidth = NSExpression(forConstantValue: 2)
                count.textColor = NSExpression(forConstantValue: grey)
                dot.circleColor = NSExpression(forConstantValue: UIColor.clear)
                dot.circleStrokeColor = NSExpression(forConstantValue: grey)
                dot.circleStrokeWidth = NSExpression(forConstantValue: 2)
            }
            for l in [cluster, dot, count] {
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

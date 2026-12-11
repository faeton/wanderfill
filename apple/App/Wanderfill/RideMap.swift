#if DEBUG
import MapLibre
import SwiftUI

/// A fully local style: the saved road extract, KML geometry and UIKit-rendered pins.
/// No remote styles, glyphs or sprites are needed to reopen it offline.
struct RideMap: UIViewRepresentable {
    let plan: RidePlan
    let offlineMap: URL?
    let progress: [String: RideProgress]
    let selected: RideStop?
    let cameraRequest: Int
    let showPosition: Bool
    let location: CLLocation?
    let running: Bool
    let onSelect: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MLNMapView {
        let map = RideMapView(frame: .zero, styleJSON: Self.style(plan, offlineMap: offlineMap))
        map.delegate = context.coordinator
        map.tintColor = Brand.onMap(Brand.river)
        map.accessibilityIdentifier = "ride.map"
        map.showsScale = true
        context.coordinator.pins(map)
        let coordinator = context.coordinator
        map.afterFirstLayout = { [weak coordinator] map in coordinator?.focus(map, animated: false) }
        return map
    }
    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        let changed = c.parent.progress != progress
        c.parent = self
        if changed { c.pins(map) }
        if map.showsUserLocation != running { map.showsUserLocation = running }
        if c.camera != cameraRequest { c.camera = cameraRequest; c.focus(map, animated: true) }
    }
    @MainActor final class Pin: MLNPointAnnotation {
        let stopID: String
        let label: String
        let muted: Bool
        init(place: RidePlace, stop: RideStop, progress: RideProgress) {
            stopID = stop.id; label = "\(stop.order)"
            muted = stop.isReference || progress != .pending
            super.init()
            coordinate = place.coordinate.coordinate; title = place.displayName
        }
        required init?(coder: NSCoder) { fatalError("Not archived") }
    }
    @MainActor final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: RideMap
        var camera = 0
        init(_ parent: RideMap) { self.parent = parent }
        func pins(_ map: MLNMapView) {
            if let old = map.annotations { map.removeAnnotations(old) }
            let pins = parent.plan.stops.flatMap { stop in
                stop.places.map { Pin(place: $0, stop: stop, progress: parent.progress[stop.id] ?? .pending) }
            }
            map.addAnnotations(pins)
        }
        func focus(_ map: MLNMapView, animated: Bool) {
            if parent.showPosition, let location = parent.location {
                map.setCenter(location.coordinate, zoomLevel: 14, animated: animated)
            } else if let stop = parent.selected, let first = stop.places.first {
                map.setCenter(first.coordinate.coordinate, zoomLevel: 14, animated: animated)
            } else {
                let places = parent.plan.places.map(\.coordinate)
                let points = places.isEmpty ? parent.plan.routes.flatMap { $0 } : places
                guard let first = points.first else { return }
                let bounds = MLNCoordinateBounds(
                    sw: CLLocationCoordinate2D(latitude: points.map(\.latitude).min() ?? first.latitude,
                                               longitude: points.map(\.longitude).min() ?? first.longitude),
                    ne: CLLocationCoordinate2D(latitude: points.map(\.latitude).max() ?? first.latitude,
                                               longitude: points.map(\.longitude).max() ?? first.longitude))
                if bounds.ne.latitude - bounds.sw.latitude < 0.001 && bounds.ne.longitude - bounds.sw.longitude < 0.001 {
                    map.setCenter(first.coordinate, zoomLevel: 14, animated: animated)
                } else {
                    map.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40),
                                                   animated: animated, completionHandler: nil)
                }
            }
        }
        func mapView(_ mapView: MLNMapView, didSelect annotation: any MLNAnnotation) {
            if let pin = annotation as? Pin { parent.onSelect(pin.stopID) }
        }
        func mapView(_ mapView: MLNMapView, imageFor annotation: any MLNAnnotation) -> MLNAnnotationImage? {
            guard let pin = annotation as? Pin else { return nil }
            let key = "ride-\(pin.label)-\(pin.muted)"
            if let image = mapView.dequeueReusableAnnotationImage(withIdentifier: key) { return image }
            let image = UIGraphicsImageRenderer(size: CGSize(width: 34, height: 34)).image { _ in
                (pin.muted ? UIColor.darkGray : Brand.onMap(Brand.parcel)).setFill()
                UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 30, height: 30)).fill()
                UIColor.white.setStroke()
                let ring = UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 30, height: 30)); ring.lineWidth = 2; ring.stroke()
                let text = pin.label as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 13), .foregroundColor: UIColor.white]
                let size = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: (34 - size.width) / 2, y: (34 - size.height) / 2), withAttributes: attrs)
            }
            return MLNAnnotationImage(image: image, reuseIdentifier: key)
        }
    }

    static func style(_ plan: RidePlan, offlineMap: URL?) -> String {
        var sources: [String: Any] = [:]
        var layers: [[String: Any]] = [["id": "background", "type": "background", "paint": ["background-color": "#c4d9dd"]]]
        if let file = offlineMap ?? Bundle.main.url(forResource: "world-z6", withExtension: "pmtiles") {
            sources["base"] = ["type": "vector", "url": "pmtiles://" + file.absoluteString,
                               "attribution": "© OpenStreetMap contributors · Protomaps"]
            for (id, color) in [("earth", "#eef1ec"), ("landuse", "#dee7d8"), ("water", "#c4d9dd"), ("buildings", "#c6cdc3")] {
                layers.append(["id": id, "type": "fill", "source": "base", "source-layer": id,
                               "paint": ["fill-color": color]])
            }
            layers.append(["id": "roads-edge", "type": "line", "source": "base", "source-layer": "roads",
                           "paint": ["line-color": "#aaa99f", "line-width": 3.5]])
            layers.append(["id": "roads", "type": "line", "source": "base", "source-layer": "roads",
                           "paint": ["line-color": "#ffffff", "line-width": 2]])
        }
        func geometry(_ type: String, _ coordinates: Any) -> [String: Any] {
            ["type": "Feature", "properties": [:], "geometry": ["type": type, "coordinates": coordinates]]
        }
        sources["park"] = ["type": "geojson", "data": ["type": "FeatureCollection", "features":
            plan.polygons.map { geometry("Polygon", $0.map { $0.map(\.geoJSON) }) }]]
        sources["route"] = ["type": "geojson", "data": ["type": "FeatureCollection", "features":
            plan.routes.map { geometry("LineString", $0.map(\.geoJSON)) }]]
        layers += [
            ["id": "park-fill", "type": "fill", "source": "park", "paint": ["fill-color": "#2b6f73", "fill-opacity": 0.12]],
            ["id": "park-edge", "type": "line", "source": "park", "paint": ["line-color": "#2b6f73", "line-width": 1]],
            ["id": "route", "type": "line", "source": "route", "paint": ["line-color": "#d46233", "line-width": 3, "line-dasharray": [2, 1]]],
        ]
        let style: [String: Any] = ["version": 8, "sources": sources, "layers": layers]
        return String(decoding: try! JSONSerialization.data(withJSONObject: style), as: UTF8.self)
    }
}

private final class RideMapView: MLNMapView {
    var afterFirstLayout: ((MLNMapView) -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let action = afterFirstLayout else { return }
        afterFirstLayout = nil
        action(self)
    }
}
#endif

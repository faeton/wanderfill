#if DEBUG
import MapLibre
import SwiftUI

/// Where the map looks, kept in the model so that a fold (a new map view in a new place)
/// opens where the old one was.
struct RideCamera: Equatable {
    var latitude: Double, longitude: Double, zoom: Double
}

/// A fully local style: the saved road extract, KML geometry, and the stops as a symbol
/// layer of images drawn here. No remote styles, glyphs or sprites are needed offline.
///
/// The pins are a style layer rather than annotations so that their order is ours: the
/// selected stop over pending ones, pending ones (the lower number on top) over area labels,
/// Done and Later smallest and lowest. A tap picks the topmost stop within 22 pt of it.
/// VoiceOver reads the map as one element; every stop's action is a row of the list.
struct RideMap: UIViewRepresentable {
    let plan: RidePlan
    let offlineMap: URL?
    let progress: [String: RideProgress]
    let selected: RideStop?
    let cameraRequest: Int
    /// Changes when the stops shown change (a day picked, a stop moved): the map refits.
    let revision: UUID
    let showPosition: Bool
    let location: CLLocation?
    let running: Bool
    /// What floats over the map: the camera centres and fits in what is left.
    let overlayInsets: UIEdgeInsets
    let savedCamera: RideCamera?
    let onCamera: (RideCamera) -> Void
    let onSelect: (String) -> Void

    /// Half the largest pin and a little air, so that a fitted pin is whole.
    static let pinMargin: CGFloat = 24

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MLNMapView {
        let map = RideMapView(frame: .zero, styleJSON: Self.style(plan, offlineMap: offlineMap))
        map.delegate = context.coordinator
        map.tintColor = Brand.onMap(Brand.river)
        // The scale bar drew a stray "0" under the caption; the wordmark and the "i" sat on
        // the pins. The attribution is written by `RideMapPane` instead.
        map.showsScale = false
        map.logoView.isHidden = true
        map.attributionButton.isHidden = true
        map.contentInset = overlayInsets
        map.isAccessibilityElement = true
        map.accessibilityLabel = "Trip map"
        map.accessibilityHint = "Each stop on the map is also a row of the list."
        map.accessibilityIdentifier = "ride.map"
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        for recognizer in map.gestureRecognizers ?? [] {
            if let other = recognizer as? UITapGestureRecognizer, other.numberOfTapsRequired == 2 {
                tap.require(toFail: other)
            }
        }
        map.addGestureRecognizer(tap)
        // A style given as JSON can finish loading inside the initializer, before there is a
        // delegate to tell: add the stops' layer now if so.
        if let style = map.style, style.layer(withIdentifier: "stops") == nil {
            context.coordinator.mapView(map, didFinishLoading: style)
        }
        let coordinator = context.coordinator
        coordinator.revision = revision; coordinator.camera = cameraRequest
        map.afterFirstLayout = { [weak coordinator] map in
            guard let coordinator else { return }
            if let saved = coordinator.parent.savedCamera {
                map.setCenter(CLLocationCoordinate2D(latitude: saved.latitude, longitude: saved.longitude),
                              zoomLevel: saved.zoom, animated: false)
            } else {
                coordinator.focus(map, animated: false)
            }
            coordinator.ready = true
            coordinator.describe(map)
        }
        return map
    }
    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        if map.contentInset != overlayInsets { map.setContentInset(overlayInsets, animated: false, completionHandler: nil) }
        c.updatePins(map)
        if map.showsUserLocation != running { map.showsUserLocation = running }
        if c.revision != revision {
            c.revision = revision; c.focus(map, animated: true)
        } else if c.camera != cameraRequest {
            c.camera = cameraRequest; c.focus(map, animated: true)
        }
    }

    @MainActor final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: RideMap
        var camera = 0
        var revision = UUID()
        var ready = false
        private var images: Set<String> = []
        private var shown: [String] = []
        init(_ parent: RideMap) { self.parent = parent }

        enum Look: String { case selected, pending, label, muted }
        private func look(_ stop: RideStop) -> Look {
            if stop.id == parent.selected?.id { return .selected }
            if stop.isReference { return .label }
            return (parent.progress[stop.id] ?? .pending) == .pending ? .pending : .muted
        }
        /// Higher is drawn on top; within a kind, the lower stop number.
        private func z(_ look: Look, _ order: Int) -> Double {
            let base: Double = switch look { case .selected: 4000; case .pending: 3000; case .label: 2000; case .muted: 1000 }
            return base - Double(min(order, 999))
        }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            guard style.layer(withIdentifier: "stops") == nil else { return }
            images = []; shown = []
            let source = MLNShapeSource(identifier: "stops", features: [], options: nil)
            style.addSource(source)
            let layer = MLNSymbolStyleLayer(identifier: "stops", source: source)
            layer.iconImageName = NSExpression(forKeyPath: "icon")
            layer.iconAllowsOverlap = NSExpression(forConstantValue: true)
            layer.iconIgnoresPlacement = NSExpression(forConstantValue: true)
            layer.symbolSortKey = NSExpression(forKeyPath: "z")
            style.addLayer(layer)
            updatePins(mapView)
        }

        func updatePins(_ map: MLNMapView) {
            guard let style = map.style, let source = style.source(withIdentifier: "stops") as? MLNShapeSource else { return }
            var features: [MLNPointFeature] = []
            var signature: [String] = []
            for stop in parent.plan.stops {
                let look = look(stop)
                let icon = "ride-\(stop.order)-\(look.rawValue)"
                if !images.contains(icon) {
                    style.setImage(Self.image(label: "\(stop.order)", look: look), forName: icon)
                    images.insert(icon)
                }
                for place in stop.places {
                    let feature = MLNPointFeature()
                    feature.coordinate = place.coordinate.coordinate
                    feature.attributes = ["icon": icon, "z": z(look, stop.order), "stop": stop.id]
                    features.append(feature)
                    signature.append("\(place.id)=\(icon)")
                }
            }
            guard signature != shown else { return }
            shown = signature
            source.shape = MLNShapeCollectionFeature(shapes: features)
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let map = recognizer.view as? MLNMapView else { return }
            let point = recognizer.location(in: map)
            let rect = CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
            let hits = map.visibleFeatures(in: rect, styleLayerIdentifiers: ["stops"])
            let best = hits.max { a, b in
                let za = (a.attribute(forKey: "z") as? NSNumber)?.doubleValue ?? 0
                let zb = (b.attribute(forKey: "z") as? NSNumber)?.doubleValue ?? 0
                if za != zb { return za < zb }
                return distance(a, point, map) > distance(b, point, map)
            }
            if let id = best?.attribute(forKey: "stop") as? String { parent.onSelect(id) }
        }
        private func distance(_ feature: MLNFeature, _ point: CGPoint, _ map: MLNMapView) -> CGFloat {
            let p = map.convert(feature.coordinate, toPointTo: map)
            return hypot(p.x - point.x, p.y - point.y)
        }

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            describe(mapView)
            guard ready else { return }
            let c = mapView.centerCoordinate
            parent.onCamera(RideCamera(latitude: c.latitude, longitude: c.longitude, zoom: mapView.zoomLevel))
        }
        /// The camera as the map's accessibility value: what a UI test reads to prove a drag
        /// panned the map and a pinch zoomed it.
        func describe(_ map: MLNMapView) {
            let c = map.centerCoordinate
            map.accessibilityValue = String(format: "centre %.5f, %.5f; zoom %.2f", c.latitude, c.longitude, map.zoomLevel)
        }

        func focus(_ map: MLNMapView, animated: Bool) {
            if parent.showPosition, let location = parent.location {
                map.setCenter(location.coordinate, zoomLevel: max(map.zoomLevel, 15), animated: animated)
            } else if let stop = parent.selected, let first = stop.places.first {
                map.setCenter(first.coordinate.coordinate, zoomLevel: max(map.zoomLevel, 15), animated: animated)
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
                    map.setCenter(first.coordinate, zoomLevel: 15, animated: animated)
                } else {
                    let m = RideMap.pinMargin
                    map.setVisibleCoordinateBounds(bounds, edgePadding: UIEdgeInsets(top: m, left: m, bottom: m, right: m),
                                                   animated: animated, completionHandler: nil)
                }
            }
        }

        /// A numbered disc. Pending: brand orange, 30 pt; selected: 40 pt with a river ring;
        /// area labels: an outlined white disc; Done and Later: 22 pt grey.
        static func image(label: String, look: Look) -> UIImage {
            let size: CGFloat = switch look { case .selected: 40; case .pending: 30; case .label: 26; case .muted: 22 }
            let format = UIGraphicsImageRendererFormat(); format.scale = 3
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { _ in
                let disc = CGRect(x: 1.5, y: 1.5, width: size - 3, height: size - 3)
                let grey = UIColor(white: 0.42, alpha: 1)
                let fill: UIColor = switch look {
                case .selected, .pending: Brand.onMap(Brand.parcel)
                case .label: .white
                case .muted: grey
                }
                fill.setFill(); UIBezierPath(ovalIn: disc).fill()
                let ring = UIBezierPath(ovalIn: disc)
                ring.lineWidth = look == .selected ? 3 : 2
                (look == .selected ? Brand.onMap(Brand.river) : look == .label ? grey : .white).setStroke()
                ring.stroke()
                let font = UIFont.systemFont(ofSize: look == .muted ? 10 : look == .selected ? 16 : 13, weight: .bold)
                let text = label as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: look == .label ? UIColor(white: 0.25, alpha: 1) : UIColor.white]
                let t = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: (size - t.width) / 2, y: (size - t.height) / 2), withAttributes: attrs)
            }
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
    /// MapLibre answers its own ("Zoom 11x"); ours says where the camera is.
    var cameraText: String?
    override var accessibilityValue: String? {
        get { cameraText ?? super.accessibilityValue }
        set { cameraText = newValue }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let action = afterFirstLayout else { return }
        afterFirstLayout = nil
        action(self)
    }
}
#endif

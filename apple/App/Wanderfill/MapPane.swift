// The one MapLibre map (section 11.2): the base map, the NomadMania `regions` layer on top,
// and a tap that picks a region by its feature id. Signed out there is no visited fill;
// the picked region is outlined in river. Nothing here needs the token.
import MapLibre
import SwiftUI

/// OpenFreeMap `positron` online (step one of section 10.4), or the bundled Protomaps
/// extract with `-base offline`.
private func baseStyleURL() -> URL {
    let online = URL(string: "https://tiles.openfreemap.org/styles/positron")!
    guard UserDefaults.standard.string(forKey: "base") == "offline",
          let file = Bundle.main.url(forResource: "world-z6", withExtension: "pmtiles")
    else { return online }
    func fill(_ id: String, _ layer: String, _ color: String) -> [String: Any] {
        ["id": id, "type": "fill", "source": "base", "source-layer": layer,
         "paint": ["fill-color": color]]
    }
    let style: [String: Any] = [
        "version": 8,
        "sources": ["base": ["type": "vector", "url": "pmtiles://" + file.absoluteString,
                             "attribution": "Protomaps, OpenStreetMap"]],
        "layers": [
            ["id": "background", "type": "background", "paint": ["background-color": "#c4cbd0"]],
            fill("earth", "earth", "#eceeed"), fill("water", "water", "#c4cbd0"),
            ["id": "boundaries", "type": "line", "source": "base", "source-layer": "boundaries",
             "paint": ["line-color": "#9aa0a6", "line-width": 0.6]],
        ],
    ]
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("offline.json")
    guard let data = try? JSONSerialization.data(withJSONObject: style),
          (try? data.write(to: url)) != nil else { return online }
    return url
}

struct MapPane: UIViewRepresentable {
    @Binding var area: MapArea
    @Binding var region: RegionPick?
    /// How much of the map's bottom a sheet covers, in points: the picked region is moved
    /// into what is left (the folded Duo's sheet hid it, 2026-12-08).
    var coveredBottom: CGFloat = 0

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FittingMapView {
        let map = FittingMapView(frame: .zero, styleURL: baseStyleURL())
        map.seen = area
        map.delegate = context.coordinator
        map.logoView.isHidden = false
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.tapped(_:)))
        // The map's own double-tap zoom goes first; a single tap waits for it to fail.
        for g in map.gestureRecognizers ?? [] {
            if let t = g as? UITapGestureRecognizer, t.numberOfTapsRequired == 2 {
                tap.require(toFail: t)
            }
        }
        map.addGestureRecognizer(tap)
        let coordinator = context.coordinator
        map.didRefit = { [weak map] in if let map { coordinator.reveal(map) } }
        return map
    }

    func updateUIView(_ map: FittingMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.highlight(map, region?.id)
        if region == nil { context.coordinator.picked = nil }
        if map.coveredBottom != coveredBottom {
            map.coveredBottom = coveredBottom
            context.coordinator.reveal(map)
        }
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: MapPane
        private var shown: Int?? = .none
        /// The picked region's extent, from the tile features under the tap.
        var picked: MLNCoordinateBounds?

        init(_ parent: MapPane) { self.parent = parent }

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            let source = MLNVectorTileSource(
                identifier: "nm-regions",
                tileURLTemplates: ["https://maps.nomadmania.travel/tiles/regions/{z}/{x}/{y}.pbf"],
                options: [.minimumZoomLevel: 0, .maximumZoomLevel: 10])
            style.addSource(source)
            let fill = MLNFillStyleLayer(identifier: "nm-regions-fill", source: source)
            fill.sourceLayerIdentifier = "regions"
            fill.fillColor = NSExpression(forConstantValue: UIColor(Brand.contour))
            fill.fillOpacity = NSExpression(forConstantValue: 0.08)
            style.addLayer(fill)
            let line = MLNLineStyleLayer(identifier: "nm-regions-line", source: source)
            line.sourceLayerIdentifier = "regions"
            line.lineColor = NSExpression(forConstantValue: UIColor(Brand.muted).withAlphaComponent(0.6))
            line.lineWidth = NSExpression(forConstantValue: 0.5)
            style.addLayer(line)
            let picked = MLNLineStyleLayer(identifier: "nm-regions-picked", source: source)
            picked.sourceLayerIdentifier = "regions"
            picked.lineColor = NSExpression(forConstantValue: UIColor(Brand.river))
            picked.lineWidth = NSExpression(forConstantValue: 3)
            picked.predicate = Self.picking(nil)
            style.addLayer(picked)
            shown = .none
            highlight(mapView, parent.region?.id)
        }

        func highlight(_ map: MLNMapView, _ id: Int?) {
            guard shown != .some(id),
                  let layer = map.style?.layer(withIdentifier: "nm-regions-picked")
                    as? MLNLineStyleLayer else { return }
            layer.predicate = Self.picking(id)
            shown = .some(id)
        }

        /// MapLibre takes no constant predicate (`NSPredicate(value:)` throws when a layer
        /// is filtered by it), so "none" is an id no feature has.
        static func picking(_ id: Int?) -> NSPredicate {
            NSPredicate(format: "$featureIdentifier == %d", id ?? -1)
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MLNMapView else { return }
            let hit = map.visibleFeatures(at: g.location(in: map),
                                          styleLayerIdentifiers: ["nm-regions-fill"])
            let id = (hit.first?.identifier as? NSNumber)?.intValue
            // A region crossing tiles comes back as one feature per tile: join them all.
            picked = nil
            if let id {
                for case let f as MLNOverlay & MLNFeature in hit
                    where (f.identifier as? NSNumber)?.intValue == id {
                    picked = picked.map { union($0, f.overlayBounds) } ?? f.overlayBounds
                }
            }
            parent.region = id.map(RegionPick.init)
            reveal(map)
        }

        /// Moves the picked region into the part of the map nothing covers (the search bar
        /// on top, a sheet below), centred there, and zooms out only if it does not fit.
        /// Nothing moves if it is in view already.
        func reveal(_ map: MLNMapView) {
            guard let b = picked, map.bounds.width > 0 else { return }
            let covered = (map as? FittingMapView)?.coveredBottom ?? 0
            let free = CGRect(x: 0, y: 72, width: map.bounds.width,
                              height: map.bounds.height - 72 - covered)
            guard free.height > 120 else { return }
            let r = map.convert(b, toRectTo: map)
            if free.insetBy(dx: 8, dy: 8).contains(r) { return }
            let s = min(1, (free.width - 48) / max(r.width, 1),
                        (free.height - 48) / max(r.height, 1))
            let d = CGPoint(x: free.midX - map.bounds.midX, y: free.midY - map.bounds.midY)
            let centre = map.convert(CGPoint(x: r.midX - d.x / s, y: r.midY - d.y / s),
                                     toCoordinateFrom: map)
            map.setCenter(centre, zoomLevel: map.zoomLevel + log2(s), animated: true)
        }

        private func union(_ a: MLNCoordinateBounds, _ b: MLNCoordinateBounds)
            -> MLNCoordinateBounds {
            MLNCoordinateBounds(
                sw: CLLocationCoordinate2D(latitude: min(a.sw.latitude, b.sw.latitude),
                                           longitude: min(a.sw.longitude, b.sw.longitude)),
                ne: CLLocationCoordinate2D(latitude: max(a.ne.latitude, b.ne.latitude),
                                           longitude: max(a.ne.longitude, b.ne.longitude)))
        }

        /// Only a move the owner made is remembered. On the Duo a fold resizes and rotates
        /// the old map before it goes, and the area it showed then was kept: the folded map
        /// opened on the Pacific (2026-12-08).
        func mapView(_ mapView: MLNMapView, regionDidChangeWith reason: MLNCameraChangeReason,
                     animated: Bool) {
            let gestures: MLNCameraChangeReason = [
                .gesturePan, .gesturePinch, .gestureRotate, .gestureZoomIn, .gestureZoomOut,
                .gestureOneFingerZoom, .gestureTilt,
            ]
            guard !reason.isDisjoint(with: gestures),
                  let map = mapView as? FittingMapView, let seen = map.remember() else { return }
            if parent.area != seen { parent.area = seen }
        }
    }
}

/// Keeps the same area in view when the view changes size: the Duo unfolding, a rotation,
/// an iPad window resized (measured on the Duo, 2026-12-08, in the map spike). The camera
/// is set only once the view has a size, and the area last seen is fitted again on every
/// later size change.
final class FittingMapView: MLNMapView {
    var seen: MapArea = .start
    var coveredBottom: CGFloat = 0
    /// Called after the area is fitted to a new size, so a picked region can be revealed.
    var didRefit: (() -> Void)?
    private var fittedSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 0, size.height > 0, size != fittedSize else { return }
        fittedSize = size
        let b = MLNCoordinateBounds(
            sw: CLLocationCoordinate2D(latitude: seen.south, longitude: seen.west),
            ne: CLLocationCoordinate2D(latitude: seen.north, longitude: seen.east))
        setVisibleCoordinateBounds(b, animated: false)
        didRefit?()
    }

    /// The area in view, once the view has been fitted at its current size.
    func remember() -> MapArea? {
        guard bounds.size == fittedSize, fittedSize.width > 0 else { return nil }
        let b = visibleCoordinateBounds
        seen = MapArea(south: b.sw.latitude, west: b.sw.longitude,
                       north: b.ne.latitude, east: b.ne.longitude)
        return seen
    }
}

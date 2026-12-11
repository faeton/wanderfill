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
    @Binding var pick: MapPick?
    /// The profile's marks when signed in and read; nil otherwise (no visited fill, every
    /// object hollow).
    var marks: ProfileMarks?
    /// A change flies the map to `here`.
    var flyRequest = 0
    var here: CLLocationCoordinate2D?
    var showsUser = false
    /// How much of the map's bottom a sheet covers, in points: the picked region is moved
    /// into what is left (the folded Duo's sheet hid it, 2026-12-08).
    var coveredBottom: CGFloat = 0
    /// Where the owner's photos were taken (PhotoDots.swift); nil hides the layer.
    var photoDots: PhotoDots?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> FittingMapView {
        let map = FittingMapView(frame: .zero, styleURL: baseStyleURL())
        map.seen = area
        map.delegate = context.coordinator
        map.logoView.isHidden = false
        // "You are here" is river (11.0), as every action is.
        map.tintColor = UIColor(Brand.river)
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
        let c = context.coordinator
        c.parent = self
        c.highlight(map, pick)
        c.paint(map, marks)
        c.group(map, marks)
        PhotoDotsLayer.update(map, photoDots, shown: &c.photosShown)
        if pick == nil { c.picked = nil }
        if map.showsUserLocation != showsUser { map.showsUserLocation = showsUser }
        if flyRequest != c.flown, let here {
            c.flown = flyRequest
            map.setCenter(here, zoomLevel: max(map.zoomLevel, 12), animated: true)
            // Remembered as if the owner had moved there.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak map] in
                if let seen = map?.remember(), area != seen { area = seen }
            }
        }
        if map.coveredBottom != coveredBottom {
            map.coveredBottom = coveredBottom
            context.coordinator.reveal(map)
        }
    }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        var parent: MapPane
        private var shown: MapPick?? = .none
        private var painted: ProfileMarks?? = .none
        var flown = 0
        /// The version of the photo dots on the map; nil while hidden.
        var photosShown: Int?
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
            fill.fillColor = NSExpression(forConstantValue: Brand.onMap(Brand.contour))
            fill.fillOpacity = NSExpression(forConstantValue: 0.08)
            style.addLayer(fill)
            let line = MLNLineStyleLayer(identifier: "nm-regions-line", source: source)
            line.sourceLayerIdentifier = "regions"
            line.lineColor = NSExpression(forConstantValue: Brand.onMap(Brand.muted).withAlphaComponent(0.6))
            line.lineWidth = NSExpression(forConstantValue: 0.5)
            style.addLayer(line)
            let picked = MLNLineStyleLayer(identifier: "nm-regions-picked", source: source)
            picked.sourceLayerIdentifier = "regions"
            picked.lineColor = NSExpression(forConstantValue: Brand.onMap(Brand.river))
            picked.lineWidth = NSExpression(forConstantValue: 3)
            picked.predicate = Self.picking(nil)
            style.addLayer(picked)
            // The owner's visited regions: a pale yellow fill and nothing else (11.2).
            let visited = MLNFillStyleLayer(identifier: "nm-regions-visited", source: source)
            visited.sourceLayerIdentifier = "regions"
            visited.fillColor = NSExpression(forConstantValue: Brand.visitedFill)
            visited.fillOpacity = NSExpression(forConstantValue: 0.3)
            visited.predicate = Self.none
            style.insertLayer(visited, below: line)
            PhotoDotsLayer.install(style)
            photosShown = nil
            addSeries(style)
            addGroups(style)
            shown = .none
            painted = .none
            highlight(mapView, parent.pick)
            paint(mapView, parent.marks)
            group(mapView, parent.marks)
            PhotoDotsLayer.update(mapView, parent.photoDots, shown: &photosShown)
        }

        /// Every series object, from `series2`. Below z9 the layer is decimated (a z4 sweep
        /// found 31 of 211 capitals), so the dots appear from z9 on, where it is complete.
        private func addSeries(_ style: MLNStyle) {
            let source = MLNVectorTileSource(
                identifier: "nm-series",
                tileURLTemplates: ["https://maps.nomadmania.travel/tiles/series2/{z}/{x}/{y}.pbf"],
                options: [.minimumZoomLevel: 9, .maximumZoomLevel: 15])
            style.addSource(source)
            func dots(_ id: String, fill: UIColor, stroke: UIColor) -> MLNCircleStyleLayer {
                let l = MLNCircleStyleLayer(identifier: id, source: source)
                l.sourceLayerIdentifier = "series"
                l.minimumZoomLevel = 9
                l.circleRadius = NSExpression(forConstantValue: 6)
                l.circleColor = NSExpression(forConstantValue: fill)
                l.circleStrokeColor = NSExpression(forConstantValue: stroke)
                l.circleStrokeWidth = NSExpression(forConstantValue: 2)
                return l
            }
            // Not ticked: hollow. Ticked: filled. A series whose list was not read: grey.
            let open = dots("nm-series-open", fill: Brand.onMap(Brand.sheet), stroke: Brand.onMap(Brand.ink))
            let ticked = dots("nm-series-ticked", fill: Brand.onMap(Brand.ink), stroke: Brand.onMap(Brand.sheet))
            ticked.predicate = Self.none
            let unread = dots("nm-series-unread", fill: Brand.onMap(Brand.atlas),
                              stroke: Brand.onMap(Brand.unread))
            unread.predicate = Self.none
            let picked = dots("nm-series-picked", fill: .clear, stroke: Brand.onMap(Brand.river))
            picked.circleRadius = NSExpression(forConstantValue: 11)
            picked.circleStrokeWidth = NSExpression(forConstantValue: 3)
            picked.predicate = Self.none
            for l in [open, ticked, unread, picked] { style.addLayer(l) }
        }

        // -- groups below z9, from the bundled file ------------------------------------------

        private static var groupPoints: [ObjectGroups.Point]?
        private static var groupsGeneration = 0
        private var groupsBuilt = -1
        static func forgetGroups() { groupPoints = nil; groupsGeneration += 1 }
        private struct GroupKey: Equatable { let ticked: Set<Int>?; let read: Set<Int>? }
        private var groupsTicked: GroupKey?
        private var groupsBuilding = false

        private func addGroups(_ style: MLNStyle) {
            let options: [MLNShapeSourceOption: Any] = [
                .clustered: true,
                .clusterRadius: 60,
                .maximumZoomLevelForClustering: 8,
                .clusterProperties: [
                    "ticked": [NSExpression(format: "sum:({$featureAccumulated, ticked})"),
                               NSExpression(forKeyPath: "ticked")],
                    "known": [NSExpression(format: "min:({$featureAccumulated, known})"),
                              NSExpression(forKeyPath: "known")],
                ],
            ]
            let source = MLNShapeSource(identifier: "nm-groups", shape: nil, options: options)
            style.addSource(source)
            let ink = Brand.onMap(Brand.ink), sheet = Brand.onMap(Brand.sheet)
            let grey = Brand.onMap(Brand.unread)

            let circle = MLNCircleStyleLayer(identifier: "nm-groups-circle", source: source)
            circle.maximumZoomLevel = 9
            circle.predicate = NSPredicate(format: "cluster == YES")
            // Sized for its label: "87" alone, or "101/123" with ticks, at most twice the
            // digits of the total and a slash (ticked is never more than the total).
            circle.circleRadius = NSExpression(
                format: "TERNARY(known == 1 AND ticked > 0, "
                    + "mgl_step:from:stops:(point_count, 16, %@), "
                    + "mgl_step:from:stops:(point_count, 14, %@))",
                [10: 20, 100: 26, 1000: 32], [10: 16, 100: 19, 1000: 23])
            circle.circleColor = NSExpression(forConstantValue: sheet.withAlphaComponent(0.92))
            circle.circleStrokeColor = NSExpression(forConstantValue: ink)
            circle.circleStrokeWidth = NSExpression(
                format: "TERNARY(known == 1 AND ticked > 0, 2.5, 1.5)")
            style.addLayer(circle)

            let label = MLNSymbolStyleLayer(identifier: "nm-groups-count", source: source)
            label.maximumZoomLevel = 9
            label.predicate = NSPredicate(format: "cluster == YES")
            // "87", or "2/87" once the ticks are read and some are: ticked of all, both
            // shortened past a thousand ("1.1k/2.6k"). A word
            // under the number did not fit the circle (the owner's Duo, 2026-12-09).
            label.text = NSExpression(
                format: "TERNARY(known == 1 AND ticked > 0, "
                    + "mgl_join({TERNARY(ticked >= 1000, "
                    + "mgl_join({CAST(floor:(ticked / 100) / 10, 'NSString'), 'k'}), "
                    + "CAST(ticked, 'NSString')), %@, "
                    + "CAST(point_count_abbreviated, 'NSString')}), "
                    + "CAST(point_count_abbreviated, 'NSString'))",
                "/")
            label.textFontNames = NSExpression(forConstantValue: ["Noto Sans Bold"])
            label.textFontSize = NSExpression(forConstantValue: 10.5)
            label.textColor = NSExpression(forConstantValue: ink)
            label.textAllowsOverlap = NSExpression(forConstantValue: true)
            label.textIgnoresPlacement = NSExpression(forConstantValue: true)
            style.addLayer(label)

            let single = MLNCircleStyleLayer(identifier: "nm-groups-point", source: source)
            single.maximumZoomLevel = 9
            single.predicate = NSPredicate(format: "cluster != YES")
            single.circleRadius = NSExpression(forConstantValue: 4)
            single.circleColor = NSExpression(
                format: "TERNARY(known == 0, %@, TERNARY(ticked == 1, %@, %@))",
                Brand.onMap(Brand.atlas), ink, sheet)
            single.circleStrokeColor = NSExpression(
                format: "TERNARY(known == 0, %@, TERNARY(ticked == 1, %@, %@))", grey, sheet, ink)
            single.circleStrokeWidth = NSExpression(forConstantValue: 1.5)
            style.addLayer(single)
            groupsTicked = nil
        }

        /// Fills the group source, and fills it again when the ticks change.
        func group(_ map: MLNMapView, _ marks: ProfileMarks?) {
            let key = GroupKey(ticked: marks?.ticked, read: marks?.seriesRead)

            if groupsBuilt != Self.groupsGeneration { groupsTicked = nil }
            guard groupsTicked != key, !groupsBuilding,
                  map.style?.source(withIdentifier: "nm-groups") is MLNShapeSource else { return }
            groupsBuilding = true
            Task { @MainActor [weak self, weak map] in
                if Self.groupPoints == nil {
                    Self.groupPoints = await ObjectGroups.load()?.points ?? []
                }
                var ticked = key.ticked, read = key.read
                #if DEBUG
                // `-fakeTicks YES`: four objects in five ticked, to see the longest labels.
                if UserDefaults.standard.bool(forKey: "fakeTicks") {
                    ticked = Set((Self.groupPoints ?? []).map(\.id).filter { $0 % 5 != 0 })
                    read = nil
                }
                #endif
                let data = await ObjectGroups.geoJSON(Self.groupPoints ?? [], ticked: ticked,
                                                      read: read)
                guard let self else { return }
                groupsBuilding = false
                guard let map, let source = map.style?.source(withIdentifier: "nm-groups")
                        as? MLNShapeSource,
                      let shape = try? MLNShape(data: data, encoding: String.Encoding.utf8.rawValue)
                else { return }
                source.shape = shape
                groupsTicked = key
                groupsBuilt = Self.groupsGeneration
                // The marks may have changed while it was built.
                group(map, parent.marks)
            }
        }

        static let groupLayers: Set<String> = ["nm-groups-circle", "nm-groups-point"]

        static let objectLayers = ["nm-series-open", "nm-series-ticked", "nm-series-unread"]
        /// MapLibre takes no constant predicate, so "none" is an id no feature has.
        static let none = NSPredicate(format: "id == -1")

        func paint(_ map: MLNMapView, _ marks: ProfileMarks?) {
            guard painted != .some(marks), let style = map.style,
                  let visited = style.layer(withIdentifier: "nm-regions-visited") as? MLNFillStyleLayer,
                  let open = style.layer(withIdentifier: "nm-series-open") as? MLNCircleStyleLayer,
                  let ticked = style.layer(withIdentifier: "nm-series-ticked") as? MLNCircleStyleLayer,
                  let unread = style.layer(withIdentifier: "nm-series-unread") as? MLNCircleStyleLayer
            else { return }
            painted = .some(marks)
            guard let marks else {
                visited.predicate = Self.none
                open.predicate = nil
                ticked.predicate = Self.none
                unread.predicate = Self.none
                return
            }
            let regions = Array(marks.visitedRegions)
            visited.predicate = regions.isEmpty ? Self.none
                : NSPredicate(format: "$featureIdentifier IN %@", regions)
            // Until the ticks are read, every object is "not read", not "not ticked".
            guard let tickedSet = marks.ticked else {
                ticked.predicate = Self.none
                open.predicate = Self.none
                unread.predicate = nil
                return
            }
            let tickedIDs = Array(tickedSet)
            let isTicked = NSPredicate(format: "id IN %@", tickedIDs.isEmpty ? [-1] : tickedIDs)
            // A series not among those read is "not read", whether its list failed or was
            // never asked for (ProfileMarks.hasRead).
            let read = marks.seriesRead
            let isUnread = NSCompoundPredicate(notPredicateWithSubpredicate: NSPredicate(
                format: "series_id IN %@", read.isEmpty ? [-1] : Array(read)))
            ticked.predicate = isTicked
            unread.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                isUnread, NSCompoundPredicate(notPredicateWithSubpredicate: isTicked)])
            open.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                NSCompoundPredicate(notPredicateWithSubpredicate: isTicked),
                NSCompoundPredicate(notPredicateWithSubpredicate: isUnread)])
        }

        func highlight(_ map: MLNMapView, _ pick: MapPick?) {
            guard shown != .some(pick), let style = map.style,
                  let region = style.layer(withIdentifier: "nm-regions-picked") as? MLNLineStyleLayer,
                  let object = style.layer(withIdentifier: "nm-series-picked") as? MLNCircleStyleLayer
            else { return }
            region.predicate = Self.picking(pick?.regionID)
            object.predicate = NSPredicate(format: "id == %d", pick?.objectID ?? -1)
            shown = .some(pick)
        }

        /// MapLibre takes no constant predicate (`NSPredicate(value:)` throws when a layer
        /// is filtered by it), so "none" is an id no feature has.
        static func picking(_ id: Int?) -> NSPredicate {
            NSPredicate(format: "$featureIdentifier == %d", id ?? -1)
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let map = g.view as? MLNMapView else { return }
            let point = g.location(in: map)
            // Below z9 a group or a lone object zooms in, to where the tiles name objects.
            if map.zoomLevel < 9 {
                let box = CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
                if let hit = map.visibleFeatures(in: box, styleLayerIdentifiers: Self.groupLayers)
                    .min(by: { distance(map.convert($0.coordinate, toPointTo: map), point)
                        < distance(map.convert($1.coordinate, toPointTo: map), point) }) {
                    let into = hit is MLNPointFeatureCluster ? min(map.zoomLevel + 2.5, 9.5) : 10
                    map.setCenter(hit.coordinate, zoomLevel: into, animated: true)
                    return
                }
            }
            if let object = object(at: point, in: map) {
                picked = nil
                parent.pick = .object(object)
                return
            }
            let hit = map.visibleFeatures(at: point,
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
            parent.pick = id.map(MapPick.region)
            reveal(map)
        }

        /// The object nearest the tap within a finger's width, if any.
        private func object(at point: CGPoint, in map: MLNMapView) -> SeriesObject? {
            let box = CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44)
            let hits = map.visibleFeatures(in: box, styleLayerIdentifiers: Set(Self.objectLayers))
            let nearest = hits.min { a, b in
                distance(map.convert(a.coordinate, toPointTo: map), point)
                    < distance(map.convert(b.coordinate, toPointTo: map), point)
            }
            guard let f = nearest, let id = Self.int(f.attribute(forKey: "id")),
                  let series = Self.int(f.attribute(forKey: "series_id")) else { return nil }
            return SeriesObject(
                id: id, seriesID: series,
                name: f.attribute(forKey: "name") as? String ?? "",
                seriesName: f.attribute(forKey: "series_name") as? String ?? "",
                description: f.attribute(forKey: "description") as? String ?? "",
                visitors: Self.int(f.attribute(forKey: "no_visited")),
                latitude: f.coordinate.latitude, longitude: f.coordinate.longitude)
        }

        private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

        private static func int(_ v: Any?) -> Int? {
            if let n = v as? NSNumber { return n.intValue }
            if let s = v as? String { return Int(s) }
            return nil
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

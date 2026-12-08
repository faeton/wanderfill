// Phase 0 map spike: the NomadMania `regions` layer over a free base map, visited regions
// filled by an expression on the feature's id, everything else muted.
//
// Launch argument `-tiles` picks how the overlay's tiles arrive:
//   direct      MapLibre fetches maps.nomadmania.travel itself;
//   local       a tile server on 127.0.0.1 fetches, sniffs 1f 8b and inflates (Gzip from
//               WanderModel), then serves plain protobuf: section 10.3's first fallback;
//   local-raw   the same server passes the gzip bytes on with no Content-Encoding, which
//               is what AGENTS.md says the tile server used to do: does MapLibre inflate
//               them by itself?
//
// The visited ids are made up. Nothing here needs the token, and nothing writes.
import MapLibre
import SwiftUI

@main
struct MapSpikeApp: App {
    var body: some Scene {
        WindowGroup { MapScreen().ignoresSafeArea() }
    }
}

enum TileMode: String {
    case direct, local, localRaw = "local-raw"
    static var current: TileMode {
        TileMode(rawValue: UserDefaults.standard.string(forKey: "tiles") ?? "") ?? .direct
    }
}

/// A handful of made-up ids, chosen only so the fill shows in one screen of Europe.
let madeUpVisited: [Int] = [244, 251, 252, 253, 254, 255, 256, 257, 258, 259, 260]

// OpenFreeMap: no key, OpenStreetMap data (ODbL), styles BSD. The spike's base map only;
// the app's is the owner's choice (section 18, decision 1).
let baseStyle = URL(string: "https://tiles.openfreemap.org/styles/positron")!

struct MapScreen: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MLNMapView {
        let map = FittingMapView(frame: .zero, styleURL: BaseMap.styleURL())
        map.delegate = context.coordinator
        NSLog("[MapSpike] map view created")
        return map
    }

    func updateUIView(_ view: MLNMapView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, @preconcurrency MLNMapViewDelegate {
        let server = LocalTileServer()

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            let mode = TileMode.current
            let template: String
            switch mode {
            case .direct:
                template = "https://maps.nomadmania.travel/tiles/regions/{z}/{x}/{y}.pbf"
            case .local, .localRaw:
                let port = server.start(inflate: mode == .local)
                template = "http://127.0.0.1:\(port)/tiles/regions/{z}/{x}/{y}.pbf"
            }
            NSLog("[MapSpike] tiles=%@ template=%@", mode.rawValue, template)
            let source = MLNVectorTileSource(identifier: "nm-regions",
                                             tileURLTemplates: [template],
                                             options: [.minimumZoomLevel: 0,
                                                       .maximumZoomLevel: 10])
            style.addSource(source)

            let visited = madeUpVisited.map { NSNumber(value: $0) }
            let isVisited: [Any] = ["in", ["id"], ["literal", visited]]

            let fill = MLNFillStyleLayer(identifier: "nm-regions-fill", source: source)
            fill.sourceLayerIdentifier = "regions"
            fill.fillColor = NSExpression(mglJSONObject: [
                "case", isVisited, "#e4572e", "#9aa5b1",
            ])
            fill.fillOpacity = NSExpression(mglJSONObject: ["case", isVisited, 0.75, 0.12])
            style.addLayer(fill)

            let line = MLNLineStyleLayer(identifier: "nm-regions-line", source: source)
            line.sourceLayerIdentifier = "regions"
            line.lineColor = NSExpression(forConstantValue: UIColor(white: 0.35, alpha: 0.6))
            line.lineWidth = NSExpression(forConstantValue: 0.5)
            style.addLayer(line)
        }

        func mapViewDidFinishRenderingMap(_ mapView: MLNMapView, fullyRendered: Bool) {
            guard fullyRendered,
                  let layer = mapView.style?.layer(withIdentifier: "nm-regions-fill")
            else { return }
            let drawn = mapView.visibleFeatures(in: mapView.bounds,
                                                styleLayerIdentifiers: [layer.identifier])
            NSLog("[MapSpike] rendered: %d region features drawn", drawn.count)
        }

        func mapView(_ mapView: MLNMapView, didFailToLoadImage name: String) -> UIImage? { nil }

        func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
            (mapView as? FittingMapView)?.remember()
        }
    }
}

/// Keeps the same area in view when the view changes size: the Duo unfolding, a rotation,
/// an iPad split. A camera set while the view had no size, or a resize that keeps the
/// zoom and the top-left corner, showed another place at another scale on the unfolded
/// Duo (2026-12-08). So the camera is set only once the view has a size, and on every
/// later size change the area last seen is fitted again.
final class FittingMapView: MLNMapView {
    // The spike's opening view: the Baltic to the Balkans, where the made-up ids are.
    private var seen = MLNCoordinateBounds(sw: CLLocationCoordinate2D(latitude: 40, longitude: 8),
                                           ne: CLLocationCoordinate2D(latitude: 61, longitude: 34))
    private var fittedSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 0, size.height > 0, size != fittedSize else { return }
        NSLog("[MapSpike] size %.0fx%.0f (was %.0fx%.0f), scale %.1f", size.width, size.height,
              fittedSize.width, fittedSize.height, window?.screen.scale ?? 0)
        fittedSize = size
        setVisibleCoordinateBounds(seen, animated: false)
    }

    /// The area in view, once the view has been fitted at its current size.
    func remember() {
        guard bounds.size == fittedSize, fittedSize.width > 0 else { return }
        seen = visibleCoordinateBounds
    }
}

/// `-base offline`: the bundled Protomaps z0–z6 extract, read as `pmtiles://file://…`, with
/// a style written here that needs nothing from the network: no labels, so no glyphs and
/// no sprites. Earth, water and boundaries only; the app's real style is section 10.4's.
enum BaseMap {
    static func styleURL() -> URL {
        guard UserDefaults.standard.string(forKey: "base") == "offline" else { return baseStyle }
        guard let file = Bundle.main.url(forResource: "world-z6", withExtension: "pmtiles") else {
            NSLog("[MapSpike] base=offline but world-z6.pmtiles is not in the bundle")
            return baseStyle
        }
        let source: [String: Any] = [
            "type": "vector", "url": "pmtiles://" + file.absoluteString,
            "attribution": "Protomaps, OpenStreetMap",
        ]
        func fill(_ id: String, _ layer: String, _ color: String) -> [String: Any] {
            ["id": id, "type": "fill", "source": "protomaps", "source-layer": layer,
             "paint": ["fill-color": color]]
        }
        let style: [String: Any] = [
            "version": 8,
            "sources": ["protomaps": source],
            "layers": [
                ["id": "background", "type": "background", "paint": ["background-color": "#c4cbd0"]],
                fill("earth", "earth", "#eceeed"),
                fill("water", "water", "#c4cbd0"),
                ["id": "boundaries", "type": "line", "source": "protomaps",
                 "source-layer": "boundaries",
                 "paint": ["line-color": "#9aa0a6", "line-width": 0.6]],
            ],
        ]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("offline-style.json")
        do {
            try JSONSerialization.data(withJSONObject: style).write(to: url)
        } catch {
            NSLog("[MapSpike] could not write the offline style: %@", "\(error)")
            return baseStyle
        }
        NSLog("[MapSpike] base=offline %@", file.path)
        return url
    }
}

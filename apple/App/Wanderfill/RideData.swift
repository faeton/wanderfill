#if DEBUG
import CoreLocation
import CryptoKit
import Foundation

struct RideCoordinate: Codable, Equatable {
    let latitude: Double
    let longitude: Double
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    var coordinate: CLLocationCoordinate2D { location.coordinate }
    var geoJSON: [Double] { [longitude, latitude] }
}

struct RidePlace: Identifiable, Equatable {
    let id: String
    let name: String
    let notes: String
    let style: String
    let coordinate: RideCoordinate
    let order: Int?
    var displayName: String { name.replacingOccurrences(of: #"^\d+\.\s*"#, with: "", options: .regularExpression) }
    var isReference: Bool { style == "label" }
}

struct RideStop: Identifiable {
    let id: String
    let order: Int
    let places: [RidePlace]
    var name: String { places.map(\.displayName).joined(separator: " · ") }
    var isReference: Bool { places.allSatisfy(\.isReference) }
    func distance(from location: CLLocation) -> Double {
        places.map { location.distance(from: $0.coordinate.location) }.min() ?? .infinity
    }
}

struct RidePlan {
    let title: String
    let notes: String
    let places: [RidePlace]
    let routes: [[RideCoordinate]]
    let polygons: [[[RideCoordinate]]]
    let routeNotes: [String]
    let warnings: [String]
    var stops: [RideStop] {
        let grouped = Dictionary(grouping: places) { place in
            place.order.map { "order:\($0)" } ?? "place:\(place.id)"
        }
        return grouped.values.map { items in
            RideStop(id: items.map(\.id).sorted().joined(separator: "+"),
                     order: items.first?.order ?? (places.firstIndex(of: items[0])! + 1),
                     places: items)
        }.sorted { $0.order == $1.order ? $0.id < $1.id : $0.order < $1.order }
    }

    static func parse(_ data: Data) throws -> RidePlan {
        guard data.count <= 10_000_000 else { throw RideImportError("KML exceeds 10 MB.") }
        let reader = RideKMLReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), reader.failure == nil else {
            throw RideImportError(reader.failure ?? "The KML is not valid XML.")
        }
        guard !reader.places.isEmpty else { throw RideImportError("No point placemarks found in this KML.") }
        guard reader.places.count <= 2_000 else { throw RideImportError("Import at most 2,000 places at a time.") }
        guard Set(reader.places.map(\.id)).count == reader.places.count else {
            throw RideImportError("Duplicate place identifiers in the KML. Nothing was imported.")
        }
        return RidePlan(title: reader.title.isEmpty ? "Imported ride" : reader.title,
                        notes: reader.notes, places: reader.places, routes: reader.routes,
                        polygons: reader.polygons, routeNotes: reader.routeNotes, warnings: reader.warnings)
    }
}

struct RideImportError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Reads geometry and source text only. It never follows links or resolves XML entities.
private final class RideKMLReader: NSObject, XMLParserDelegate {
    var title = "", notes = "", failure: String?
    var places: [RidePlace] = [], routes: [[RideCoordinate]] = []
    var polygons: [[[RideCoordinate]]] = [], routeNotes: [String] = [], warnings: [String] = []
    private var path: [String] = [], texts: [String] = []
    private var inPlacemark = false
    private var name = "", descriptionText = "", style = ""
    private var point: [RideCoordinate] = [], lines: [[RideCoordinate]] = []
    private var rings: [[RideCoordinate]] = [], shapes: [[[RideCoordinate]]] = []
    private var unsupported = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        path.append(elementName); texts.append("")
        if elementName == "Placemark" {
            inPlacemark = true; name = ""; descriptionText = ""; style = ""
            point = []; lines = []; shapes = []; unsupported = false
        }
        if elementName == "Polygon" { rings = [] }
        if ["Track", "Model", "NetworkLink", "GroundOverlay"].contains(elementName) {
            unsupported = true
            warnings.append("\(elementName) is not imported.")
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !texts.isEmpty { texts[texts.count - 1] += string }
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        self.parser(parser, foundCharacters: String(decoding: CDATABlock, as: UTF8.self))
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let text = (texts.popLast() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = path.dropLast().last
        if parent == "Document" {
            if elementName == "name" { title = text }
            if elementName == "description" { notes = text }
        }
        if inPlacemark {
            if parent == "Placemark" {
                if elementName == "name" { name = text }
                if elementName == "description" { descriptionText = text }
                if elementName == "styleUrl" { style = text.replacingOccurrences(of: "#", with: "") }
            }
            if elementName == "coordinates" {
                do {
                    let coordinates = try Self.coordinates(text)
                    if parent == "Point" {
                        guard coordinates.count == 1 else { throw RideImportError("A point must have one coordinate.") }
                        point += coordinates
                    } else if parent == "LineString" {
                        guard coordinates.count >= 2 else { throw RideImportError("A route needs at least two coordinates.") }
                        lines.append(coordinates)
                    } else if parent == "LinearRing" {
                        guard coordinates.count >= 4, coordinates.first == coordinates.last else {
                            throw RideImportError("A polygon ring is not closed.")
                        }
                        rings.append(coordinates)
                    }
                } catch { failure = "\(name): \(error.localizedDescription)"; parser.abortParsing() }
            }
            if elementName == "Polygon" { shapes.append(rings) }
            if elementName == "Placemark" {
                if point.count > 1 { failure = "Multiple points in one placemark are not supported."; parser.abortParsing() }
                if let coordinate = point.first {
                    let series = captures(#"серия\s+(\d+)\),\s*id\s+(\d+)"#, descriptionText)
                    let stable = "\(name)|\(coordinate.latitude)|\(coordinate.longitude)"
                    let digest = SHA256.hash(data: Data(stable.utf8)).map { String(format: "%02x", $0) }.joined()
                    let id = series.count == 2 ? "nm:\(series[0]):\(series[1])" : "kml:\(digest)"
                    let order = captures(#"остановка\s+(\d+)\s+из"#, descriptionText).first.flatMap(Int.init)
                    places.append(RidePlace(id: id, name: name.isEmpty ? "Unnamed place" : name,
                                            notes: descriptionText, style: style, coordinate: coordinate, order: order))
                }
                routes += lines; polygons += shapes
                if !lines.isEmpty { routeNotes.append([name, descriptionText].filter { !$0.isEmpty }.joined(separator: "\n")) }
                if point.isEmpty && lines.isEmpty && shapes.isEmpty && !unsupported {
                    warnings.append("No supported geometry: \(name)")
                }
                inPlacemark = false
            }
        }
        _ = path.popLast()
    }
    private static func coordinates(_ text: String) throws -> [RideCoordinate] {
        try text.split(whereSeparator: \.isWhitespace).map { tuple in
            let parts = tuple.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count >= 2, let lon = Double(parts[0]), let lat = Double(parts[1]),
                  lon.isFinite, lat.isFinite, (-180...180).contains(lon), (-90...90).contains(lat) else {
                throw RideImportError("Invalid coordinate; nothing was imported.")
            }
            return RideCoordinate(latitude: lat, longitude: lon)
        }
    }
    private func captures(_ pattern: String, _ value: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let match = re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { return [] }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: value).map { String(value[$0]) } }
    }
}
#endif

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
    /// The day the file puts this place on, 1 or 2 (`RideDayMarker`); nil when it says none.
    var day: Int? = nil
    var displayName: String { name.replacingOccurrences(of: #"^\d+\.\s*"#, with: "", options: .regularExpression) }
    var isReference: Bool { style == "label" }
}

struct RideStop: Identifiable {
    let id: String
    let order: Int
    let places: [RidePlace]
    var name: String { places.map(\.displayName).joined(separator: " · ") }
    var isReference: Bool { places.allSatisfy(\.isReference) }
    /// The file's day for this stop: the day its places agree on, nil when none says one
    /// or they disagree (the parser warns about that).
    var fileDay: Int? {
        let days = Set(places.compactMap(\.day))
        return days.count == 1 ? days.first : nil
    }
    func distance(from location: CLLocation) -> Double {
        places.map { location.distance(from: $0.coordinate.location) }.min() ?? .infinity
    }
}

struct RidePlan: Equatable {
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
        let plan = RidePlan(title: reader.title.isEmpty ? "Imported ride" : reader.title,
                            notes: reader.notes, places: reader.places, routes: reader.routes,
                            polygons: reader.polygons, routeNotes: reader.routeNotes, warnings: reader.warnings)
        let split = plan.stops.filter { Set($0.places.compactMap(\.day)).count > 1 }
            .map { "The places of “\($0.name)” name different days; the stop keeps the day it has." }
        guard !split.isEmpty else { return plan }
        return RidePlan(title: plan.title, notes: plan.notes, places: plan.places, routes: plan.routes,
                        polygons: plan.polygons, routeNotes: plan.routeNotes, warnings: plan.warnings + split)
    }

    /// The KML in pasted text. An agent's answer often wraps it in prose or a code fence, so
    /// the text from the first `<?xml` or `<kml` to the last `</kml>` is taken; text with no
    /// `<kml` element is refused before the parser sees it.
    static func pastedKML(_ text: String?) throws -> Data {
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RideImportError("The clipboard holds no text. Copy the KML itself, then paste.")
        }
        guard let kml = text.range(of: "<kml", options: .caseInsensitive) else {
            throw RideImportError("The clipboard text is not KML (no <kml> element). Nothing was imported.")
        }
        let declaration = text.range(of: "<?xml", options: .caseInsensitive).map { $0.lowerBound < kml.lowerBound ? $0 : kml } ?? kml
        let end = text.range(of: "</kml>", options: [.caseInsensitive, .backwards])?.upperBound ?? text.endIndex
        guard declaration.lowerBound < end else {
            throw RideImportError("The clipboard text is not KML (no <kml> element). Nothing was imported.")
        }
        return Data(text[declaration.lowerBound..<end].utf8)
    }
}

/// The two markers a placemark's description may carry beside its stop number
/// ("остановка 3 из 18"), so an agent's file can say which day a stop is for and keep a
/// place's identity across a rename:
///
/// - **Day**: `день 2` or `day 2`, any case, an optional colon, an optional "из 2" /
///   "of 2"; on a line of its own or as one item of a line separated by `,` `;` `·` `|`
///   (so "остановка 3 из 18, день 2" works). Only 1 and 2 are days; another number is
///   reported and ignored, and two different days in one description are reported and
///   ignored. Text such as "open every day 10–18" is not a marker: the word has to start
///   the line or the item.
/// - **Place id**: `place id: <id>` or `id места: <id>`, where the id is one this app
///   made (`nm:68:101` or `kml:` and 64 hex digits). The trip status export lists them.
///   A NomadMania series line in the same description wins over it.
enum RideDayMarker {
    static let pattern = #"(?:^|[,;·|])[ \t]*(?:день|day)[ \t]*:?[ \t]*(\d+)(?:[ \t]*(?:из|of)[ \t]*\d+)?[ \t\r]*(?=$|[,;·|])"#
    static let placePattern = #"(?:^|[,;·|])[ \t]*(?:place id|id места)[ \t]*:[ \t]*(nm:\d+:\d+|kml:[0-9a-f]{64})[ \t\r]*(?=$|[,;·|])"#

    /// The day named, or nil; `problem` says why a marker that was there was not used.
    static func day(in text: String) -> (day: Int?, problem: String?) {
        let values = matches(pattern, text).compactMap(Int.init)
        let distinct = Set(values)
        if distinct.isEmpty { return (nil, nil) }
        if distinct.count > 1 { return (nil, "names more than one day (\(values.map(String.init).joined(separator: ", "))); ignored") }
        let value = values[0]
        return (1...2).contains(value) ? (value, nil) : (nil, "names day \(value); only day 1 and day 2 exist; ignored")
    }
    static func placeID(in text: String) -> String? { matches(placePattern, text).first }

    private static func matches(_ pattern: String, _ text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .anchorsMatchLines]) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).map { String(text[$0]) }
        }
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
                    let marked = RideDayMarker.placeID(in: descriptionText)
                    let id = series.count == 2 ? "nm:\(series[0]):\(series[1])" : marked ?? "kml:\(digest)"
                    let order = captures(#"остановка\s+(\d+)\s+из"#, descriptionText).first.flatMap(Int.init)
                    let day = RideDayMarker.day(in: descriptionText)
                    if let problem = day.problem { warnings.append("“\(name)” \(problem).") }
                    places.append(RidePlace(id: id, name: name.isEmpty ? "Unnamed place" : name,
                                            notes: descriptionText, style: style, coordinate: coordinate,
                                            order: order, day: day.day))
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

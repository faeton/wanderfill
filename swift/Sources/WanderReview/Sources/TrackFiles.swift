import WanderModel

// Track files: a location history somebody kept or exported, as a CSV, a GPX or a
// GeoJSON file (`sources/files.py`). A track is read beside the photos and never makes a
// plan on its own (AGENTS.md section 0a).
//
// Pure functions over the file's bytes: nothing here opens a file. The port is held to
// Python by the recorded `track_file` fixtures, the track point for point and `skipped`
// to the row, because `skipped` is what says that a track is not all of its file
// (docs/swift-rebuild.md, R8): a row Python could not read is never a point here, and a
// row Python read is never one that was left out.
//
// Python is not strict about the shape of a GeoJSON file and falls over some shapes with
// an `AttributeError` or a `TypeError`. Those are ported as they are: the same files are
// refused, under the name of the same exception.

/// What a track file is refused with: the exception Python raises on the same bytes, by
/// the name of its type, and its message.
///
/// The message is Python's own, word for word, where Python chose the words (a name no
/// parser is picked for, a CSV without its three columns) and where it is ported with
/// the code that raises it. For a document that is not XML it is this reader's, under
/// the type `ParseError`: Python's has expat's wording, line and column. The same type
/// is given to the few XML documents that are refused here and that Python reads
/// (`XMLTree.swift` says which, and why).
public struct TrackFileError: Error, Equatable, CustomStringConvertible {
    /// `type(exc).__name__`
    public let pythonType: String
    public let message: String

    public init(pythonType: String, message: String) {
        self.pythonType = pythonType
        self.message = message
    }

    public var description: String { "\(pythonType): \(message)" }
}

public enum TrackFiles {
    /// `_MAX_DAYS`: of one feature. One that is over more is a mistake in the file.
    static let maxDays = 1000
    /// `GeoJsonSource.date_keys`, in the order they are asked.
    static let dateKeys = ["date", "time", "timestamp", "startTime", "endTime"]
    /// How deep coordinates may be nested for `loadEvery`. Python follows them with a
    /// function that calls itself and stops with `RecursionError` at a thousand frames,
    /// less however many the caller already had, so its own limit moves with who called
    /// it. This one is under any of them, and far over anything that is coordinates.
    static let maxNesting = 900

    /// `load`: one point a day. A CSV row is a point; of a GPX the middle fix of each
    /// day, with the day's fixes as its weight; of a GeoJSON feature its first position.
    ///
    /// The reader is picked by the end of the file's name, as `Path(path).suffix.lower()`
    /// picks it. `path` is only text here: it names the file in `Track.origin`, in each
    /// point's `source` and in an error.
    public static func load(_ bytes: [UInt8], path: String) throws(TrackFileError) -> Track {
        // A file can nest a value deeper than a thread's stack can let go of: `DeepStack`.
        try DeepStack.run { () throws(TrackFileError) in try loadHere(bytes, path: path) }
    }

    static func loadHere(_ bytes: [UInt8], path: String) throws(TrackFileError) -> Track {
        let p = PosixPath(path)
        let points: [DayPoint]
        var skipped = 0
        switch p.suffix {
        case ".csv":
            let read = try csv(bytes, p)
            points = read.points
            skipped = read.skipped
        case ".gpx", ".xml":
            points = gpx(try xml(bytes), source: "gpx:\(p.name)")
        case ".json", ".geojson":
            points = try geoJSON(try json(bytes), source: "geojson:\(p.name)")
        default:
            throw noParser(p)
        }
        return Track(points: points, origin: p.text, skipped: skipped)
    }

    /// `load_every`: every distinct place of every day, and not one for a day.
    ///
    /// `load` keeps the middle fix of a day, which is right for a stay and loses the one
    /// fix somewhere else. Here a place that is lost is a day that seems to say nothing.
    /// What cannot be read as a day and a place is counted in `skipped`: a row, a
    /// feature, a fix. A GPX waypoint or route point with no time is a bookmark or a
    /// plan, and is neither.
    public static func loadEvery(_ bytes: [UInt8], path: String) throws(TrackFileError) -> Track {
        try DeepStack.run { () throws(TrackFileError) in try loadEveryHere(bytes, path: path) }
    }

    static func loadEveryHere(_ bytes: [UInt8], path: String) throws(TrackFileError) -> Track {
        let p = PosixPath(path)
        let found: [Fix]
        let skipped: Int
        switch p.suffix {
        case ".csv":
            return try loadHere(bytes, path: path)
        case ".gpx", ".xml":
            // Every `float("nan")` is its own object in Python and equal to nothing, so
            // two fixes there are two places.
            let read = gpxEvery(try xml(bytes))
            found = distinct(read.found, nanIsOnePlace: false)
            skipped = read.skipped
        case ".json", ".geojson":
            // `json` gives one object for every `NaN` it reads, and a tuple is compared
            // by identity first: two features there are one place.
            let read = try geoJSONEvery(try json(bytes))
            found = distinct(read.found, nanIsOnePlace: true)
            skipped = read.skipped
        default:
            throw noParser(p)
        }
        let points = found.map { DayPoint(date: $0.day, lat: $0.lat, lon: $0.lon, source: p.name) }
        return Track(points: points, origin: p.text, skipped: skipped)
    }

    static func noParser(_ p: PosixPath) -> TrackFileError {
        fail("ValueError", "no parser for \(p.name); supported: .csv .gpx .json .geojson")
    }

    static func fail(_ type: String, _ message: String) -> TrackFileError {
        TrackFileError(pythonType: type, message: message)
    }

    struct Fix {
        let day: Day
        let lat: Double
        let lon: Double
    }

    /// `dict.fromkeys(found)`: each fix once, where it first stood. 0.0 and -0.0 are one
    /// place, as they are equal.
    static func distinct(_ found: [Fix], nanIsOnePlace: Bool) -> [Fix] {
        struct Key: Hashable {
            let day: Day
            let lat: Double?
            let lon: Double?
        }
        var seen = Set<Key>()
        var out: [Fix] = []
        for fix in found {
            if !nanIsOnePlace, fix.lat.isNaN || fix.lon.isNaN {
                out.append(fix)
                continue
            }
            let key = Key(day: fix.day, lat: fix.lat.isNaN ? nil : fix.lat,
                          lon: fix.lon.isNaN ? nil : fix.lon)
            if seen.insert(key).inserted { out.append(fix) }
        }
        return out
    }

    // -- CSV ----------------------------------------------------------------------------

    static let dateNames = ["date", "day", "timestamp", "time", "when"]
    static let latNames = ["lat", "latitude", "y"]
    static let lonNames = ["lon", "lng", "long", "longitude", "x"]
    static let placeNames = ["city", "place", "town", "locality", "name"]
    static let countryNames = ["country", "nation"]

    /// `CsvSource._pick`: the column whose name, lower-cased and stripped, is the first
    /// of `options` that any column has. Of two columns with one name the last.
    ///
    /// Python lower-cases with `str.lower()` and this lower-cases ASCII only. For these
    /// names it is the same: the one character outside ASCII that lower-cases into it is
    /// the Kelvin sign, to `k`, and no name here has a `k`.
    static func pick(_ header: [[UInt32]], _ options: [String]) -> [UInt32]? {
        var lower: [[UInt32]: [UInt32]] = [:]
        for h in header {
            lower[PyText.strip(h.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 })] = h
        }
        for want in options {
            if let h = lower[want.unicodeScalars.map(\.value)] { return h }
        }
        return nil
    }

    static func text(_ codePoints: [UInt32]) -> String {
        Py.text(JSONString.from(codePoints: codePoints))
    }

    /// `CsvSource.points`: a CSV with at least a date and a coordinate, its columns found
    /// by their usual names. The rows that are points, and how many of the others said
    /// something: a row with nothing in its three columns is not one that was skipped.
    static func csv(_ bytes: [UInt8], _ p: PosixPath) throws(TrackFileError)
        -> (points: [DayPoint], skipped: Int)
    {
        var reader = PyCSVReader(bytes)
        func row() throws(TrackFileError) -> [[UInt32]]? {
            do {
                return try reader.next()
            } catch {
                switch error {
                case .decode(let e): throw fail("UnicodeDecodeError", e.description)
                case .csv(let message): throw fail("Error", message)
                }
            }
        }
        // `DictReader.fieldnames`: the first row, a blank line included.
        let header = try row() ?? []
        let date = pick(header, dateNames), lat = pick(header, latNames), lon = pick(header, lonNames)
        let place = pick(header, placeNames), country = pick(header, countryNames)
        guard let date, let lat, let lon else {
            let saw = Py.repr(.array(header.map { .string(JSONString.from(codePoints: $0)) }))
            throw fail("ValueError", "\(p.text): need date, lat and lon columns; saw \(saw)")
        }
        var points: [DayPoint] = []
        var skipped = 0
        while let fields = try row() {
            if fields.isEmpty { continue }  // a blank line is no row
            // `dict(zip(fieldnames, row))`, then `None` under every name the row was too
            // short for: of two columns with one name the last has the say, also when it
            // is the one that is missing.
            var cells: [[UInt32]: [UInt32]?] = [:]
            for (name, value) in zip(header, fields) { cells.updateValue(value, forKey: name) }
            if header.count > fields.count {
                for name in header[fields.count...] { cells.updateValue(nil, forKey: name) }
            }
            func cell(_ name: [UInt32]) -> [UInt32]? { cells[name] ?? nil }
            var day = asDate(cell(date))
            let latitude = cell(lat).flatMap { PyText.float($0) }
            let longitude = cell(lon).flatMap { PyText.float($0) }
            if latitude == nil || longitude == nil { day = nil }
            guard let day, let latitude, let longitude else {
                if [date, lat, lon].contains(where: { !PyText.strip(cell($0) ?? []).isEmpty }) {
                    skipped += 1
                }
                continue
            }
            points.append(DayPoint(date: day, lat: latitude, lon: longitude,
                                   place: place.map { text(cell($0) ?? []) } ?? "",
                                   country: country.map { text(cell($0) ?? []) } ?? "",
                                   source: "csv:\(p.name)"))
        }
        return (points, skipped)
    }

    // -- GPX ----------------------------------------------------------------------------

    static let pointTags: Set<String> = ["trkpt", "wpt", "rtept"]

    static func xml(_ bytes: [UInt8]) throws(TrackFileError) -> XMLTree {
        do {
            return try XMLTree.parse(bytes)
        } catch {
            throw fail("ParseError", error.message)
        }
    }

    static func coordinate(_ el: XMLElement, _ name: String) -> Double? {
        el.attributes[name].flatMap { PyText.float($0.unicodeScalars.map(\.value)) }
    }

    /// `GpxSource.points`: GPX 1.0 and 1.1 track points, waypoints and route points,
    /// collapsed to one point a day.
    ///
    /// A day's worth of GPS is hundreds of fixes in the same place as far as a region is
    /// concerned, so the middle fix is kept, by latitude and then longitude, and the
    /// rest become its weight. A point with no time, or with a coordinate that is not a
    /// number, is passed by without a count: this reader has none.
    static func gpx(_ tree: XMLTree, source: String) -> [DayPoint] {
        var byDay: [Day: [(lat: Double, lon: Double)]] = [:]
        for el in tree.elements where pointTags.contains(el.tag) {
            guard let lat = coordinate(el, "lat"), let lon = coordinate(el, "lon") else { continue }
            // The last time that has any text, whether or not it is a day.
            var when: Day?
            for child in el.children.map({ tree.elements[$0] }) where child.tag == "time" {
                if let t = child.text, !t.isEmpty { when = asDate(t) }
            }
            guard let when else { continue }
            byDay[when, default: []].append((lat, lon))
        }
        return byDay.keys.sorted().map { day in
            let fixes = sorted(byDay[day]!)
            let middle = fixes[fixes.count / 2]
            return DayPoint(date: day, lat: middle.lat, lon: middle.lon, source: source,
                            weight: fixes.count)
        }
    }

    /// `fixes.sort()`: by latitude, then longitude.
    ///
    /// With a `nan` among them there is no order to find, and where each fix lands is
    /// what Python's own sort happens to do: it is run as Python runs it, comparison for
    /// comparison, for a day of under 64 fixes. Over that Python merges runs, which
    /// `PySort` does not port, and a day of that many fixes with a `nan` among them may
    /// have another middle here.
    static func sorted(_ fixes: [(lat: Double, lon: Double)]) -> [(lat: Double, lon: Double)] {
        if fixes.contains(where: { $0.lat.isNaN || $0.lon.isNaN }) {
            // A tuple's `<`: the first pair that is not equal decides.
            let less: ((lat: Double, lon: Double), (lat: Double, lon: Double)) -> Bool = { a, b in
                a.lat != b.lat ? a.lat < b.lat : (a.lon != b.lon ? a.lon < b.lon : false)
            }
            if let out = try? PySort.sorted(fixes, by: { (a, b) throws(PyError) in less(a, b) }) {
                return out
            }
        }
        // Stable, as Python's is: 0.0 and -0.0 stay in the order they came.
        return fixes.enumerated().sorted {
            ($0.element.lat, $0.element.lon, $0.offset) < ($1.element.lat, $1.element.lon, $1.offset)
        }.map(\.element)
    }

    /// `_gpx_every`: every fix with its day, and how many could not be read. A track
    /// point with no time is one of those. The time is the last the point has, with text
    /// or with none.
    static func gpxEvery(_ tree: XMLTree) -> (found: [Fix], skipped: Int) {
        var out: [Fix] = []
        var skipped = 0
        for el in tree.elements where pointTags.contains(el.tag) {
            let times = el.children.map { tree.elements[$0] }.filter { $0.tag == "time" }
            if times.isEmpty, el.tag != "trkpt" { continue }
            let day = times.last.flatMap { asDate($0.text ?? "") }
            if let day, let lat = coordinate(el, "lat"), let lon = coordinate(el, "lon") {
                out.append(Fix(day: day, lat: lat, lon: lon))
            } else {
                skipped += 1
            }
        }
        return (out, skipped)
    }

    // -- GeoJSON ------------------------------------------------------------------------

    /// `json.loads(path.read_text(encoding="utf-8"))`. A file read as text has its line
    /// endings made `\n` before `json` sees it, which moves the line and column in the
    /// message of a file that is not JSON.
    static func json(_ bytes: [UInt8]) throws(TrackFileError) -> JSONValue {
        do {
            let decoded = try JSONParser.decodeUTF8(bytes)
            var codePoints: [UInt32] = []
            codePoints.reserveCapacity(decoded.count)
            var i = 0
            while i < decoded.count {
                if decoded[i] == 0x0D {
                    codePoints.append(0x0A)
                    if i + 1 < decoded.count, decoded[i + 1] == 0x0A { i += 1 }
                } else {
                    codePoints.append(decoded[i])
                }
                i += 1
            }
            return try JSONParser.parse(codePoints: codePoints)
        } catch {
            throw fail(error.pythonType, error.description)
        }
    }

    /// `value.get`, which only an object has.
    static func object(_ value: JSONValue) throws(TrackFileError) -> JSONObject {
        guard case .object(let o) = value else {
            throw fail("AttributeError", "'\(Py.typeName(value))' object has no attribute 'get'")
        }
        return o
    }

    /// `for x in value`: the items of a list, the characters of a string, the keys of an
    /// object.
    static func iterate(_ value: JSONValue) throws(TrackFileError) -> [JSONValue] {
        switch value {
        case .array(let items): return items
        case .string(let s): return s.codePointArray.map { .string(JSONString.from(codePoints: [$0])) }
        case .object(let o): return o.entries.map { .string($0.key) }
        default: throw fail("TypeError", "'\(Py.typeName(value))' object is not iterable")
        }
    }

    /// `value[index]`
    static func item(_ value: JSONValue, _ index: Int) throws(TrackFileError) -> JSONValue {
        switch value {
        case .array(let items):
            guard index < items.count else { throw fail("IndexError", "list index out of range") }
            return items[index]
        case .string(let s):
            let codePoints = s.codePointArray
            guard index < codePoints.count else { throw fail("IndexError", "string index out of range") }
            return .string(JSONString.from(codePoints: [codePoints[index]]))
        case .object:
            throw fail("KeyError", "\(index)")  // its keys are text, and never a number
        default:
            throw fail("TypeError", "'\(Py.typeName(value))' object is not subscriptable")
        }
    }

    /// `float(value)`: a number as it is, `true` as 1, and text as `float` reads text.
    static func float(_ value: JSONValue) throws(TrackFileError) -> Double {
        switch value {
        case .double(let d): return d
        case .int(let n): return Double(n)
        case .bool(let b): return b ? 1.0 : 0.0
        case .bigInt(let digits):
            guard let d = Double(digits), d.isFinite else {
                throw fail("OverflowError", "int too large to convert to float")
            }
            return d
        case .string(let s):
            guard let d = PyText.float(s.codePointArray) else {
                throw fail("ValueError", "could not convert string to float: \(Py.repr(s))")
            }
            return d
        default:
            throw fail("TypeError", "float() argument must be a string or a real number, not "
                + "'\(Py.typeName(value))'")
        }
    }

    /// `str(value)` as code points: text may hold half a surrogate pair, which the date
    /// reader takes in one place.
    static func str(_ value: JSONValue) -> [UInt32] {
        if case .string(let s) = value { return s.codePointArray }
        return Py.repr(value).unicodeScalars.map(\.value)
    }

    /// `GeoJsonSource.points`: GeoJSON features with a date property, and Google's newer
    /// exports, which have the properties on the feature itself.
    ///
    /// The day is under the first of five names that gives one. The place is the first
    /// position of the geometry, however deep it lies, longitude first. A feature with
    /// no day or no coordinates is passed by without a count.
    ///
    /// Python asks the document for `.get` before it looks at what it is, so a bare list
    /// of features, which `loadEvery` reads, is an `AttributeError` here.
    static func geoJSON(_ data: JSONValue, source: String) throws(TrackFileError) -> [DayPoint] {
        let features = try object(data)["features"] ?? .array([])
        var out: [DayPoint] = []
        for value in try iterate(features) {
            let feature = try object(value)
            var properties = feature["properties"] ?? value
            if !Py.truthy(properties) { properties = .object(JSONObject()) }
            let props = try object(properties)
            var day: Day?
            for key in dateKeys {
                if let given = props[key], Py.truthy(given) {
                    day = asDate(str(given))
                    if day != nil { break }
                }
            }
            var geometry = feature["geometry"] ?? .null
            if !Py.truthy(geometry) { geometry = .object(JSONObject()) }
            var coordinates = try object(geometry)["coordinates"] ?? .null
            guard let day, Py.truthy(coordinates) else { continue }
            while case .array = try item(coordinates, 0) { coordinates = try item(coordinates, 0) }
            let lat = try float(try item(coordinates, 1))
            let lon = try float(try item(coordinates, 0))
            // `str(props.get("name", ""))`: a name that is `null` is the word `None`.
            let place = props["name"].map { Py.str($0) } ?? ""
            out.append(DayPoint(date: day, lat: lat, lon: lon, place: place, source: source))
        }
        return out
    }

    /// `_geojson_every`: every position of every feature on every day the feature gives,
    /// and how many features gave a day or a position that could not be read. What
    /// could be read of such a feature is kept.
    static func geoJSONEvery(_ data: JSONValue) throws(TrackFileError) -> (found: [Fix], skipped: Int) {
        let features: JSONValue
        switch data {
        case .array:
            features = data
        case .object(let o):
            guard let list = o["features"] else { throw fail("KeyError", "'features'") }
            features = list
        case .string:
            throw fail("TypeError", "string indices must be integers, not 'str'")
        default:
            throw fail("TypeError", "'\(Py.typeName(data))' object is not subscriptable")
        }
        var out: [Fix] = []
        var skipped = 0
        for feature in try iterate(features) {
            let (days, dated) = featureDays(feature)
            var places: [(lat: Double, lon: Double)] = []
            var coordinates: JSONValue?
            if case .object(let f) = feature, case .object(let geometry)? = f["geometry"] {
                coordinates = geometry["coordinates"]
            }
            // The positions are read whatever the days said.
            let placed = try positions(coordinates, &places, depth: 0)
            if !(dated && placed) { skipped += 1 }
            for day in days {
                for place in places { out.append(Fix(day: day, lat: place.lat, lon: place.lon)) }
            }
        }
        return (out, skipped)
    }

    /// `_feature_days`: every day of a feature, from the first that it gives to the last,
    /// and whether all of what it gives could be read. Over more than `maxDays` it is
    /// only the days given, and not good.
    static func featureDays(_ feature: JSONValue) -> (days: [Day], good: Bool) {
        guard case .object(let f) = feature, case .object(let props) = f["properties"] ?? feature else {
            return ([], false)
        }
        func given(_ key: String) -> [UInt32]? {
            guard let value = props[key], Py.truthy(value) else { return nil }
            return str(value)
        }
        let all = dateKeys.compactMap(given).map { asDate($0) }
        let days = all.compactMap { $0 }
        let start = given("startTime").flatMap { asDate($0) }
        let end = given("endTime").flatMap { asDate($0) }
        var backwards = false
        if let start, let end { backwards = start > end }
        let good = !days.isEmpty && days.count == all.count && !backwards
        if let first = days.min(), let last = days.max(), last.days(since: first) <= maxDays {
            return ((0...last.days(since: first)).map { first.adding(days: $0) }, good)
        }
        return (days, false)
    }

    /// `_positions`: every position in a GeoJSON coordinate array, however deep, and
    /// whether all of it was positions. A position is two numbers and what follows them;
    /// `true` is not a number here, and neither is one in quotes.
    ///
    /// Python's is a function that calls itself. This one keeps its own list of the
    /// arrays it is inside: nine hundred calls deep overran the half megabyte of stack a
    /// thread has on a Mac or a phone, and a file must not be able to end the process.
    /// The order is the same: depth first, so the positions come out as written and the
    /// first thing wrong is the first one met.
    static func positions(_ value: JSONValue?, _ out: inout [(lat: Double, lon: Double)], depth: Int)
        throws(TrackFileError) -> Bool
    {
        struct Open {
            let items: [JSONValue]
            var next = 0
            var all = true
            let depth: Int
        }
        let isList: (JSONValue) -> Bool = { if case .array = $0 { return true } else { return false } }
        let isNumber: (JSONValue) -> Bool = {
            switch $0 {
            case .int, .bigInt, .double: return true
            default: return false
            }
        }
        var inside: [Open] = []
        var arriving: (value: JSONValue?, depth: Int)? = (value, depth)
        while true {
            // What one array answered, or nil when it was opened to be walked.
            var answer: Bool?
            if let (value, depth) = arriving {
                arriving = nil
                if case .array(let items)? = value, !items.isEmpty {
                    if items.contains(where: isList) {
                        if depth >= maxNesting {
                            throw fail("RecursionError", "maximum recursion depth exceeded")
                        }
                        inside.append(Open(items: items, depth: depth))
                    } else if items.count >= 2, isNumber(items[0]), isNumber(items[1]) {
                        let lat = try float(items[1])
                        out.append((lat, try float(items[0])))
                        answer = true
                    } else {
                        answer = false
                    }
                } else {
                    answer = false
                }
            } else {
                // All of an array's items have answered.
                answer = inside.removeLast().all
            }
            if let answer {
                guard !inside.isEmpty else { return answer }
                // All of them are walked, and not up to the first that is not a position.
                if !answer { inside[inside.count - 1].all = false }
            }
            let top = inside.count - 1
            if inside[top].next < inside[top].items.count {
                arriving = (inside[top].items[inside[top].next], inside[top].depth + 1)
                inside[top].next += 1
            }
        }
    }
}

/// `pathlib.PurePosixPath(text)`: the path as `str()` writes it back, its last part, and
/// that part's suffix. Nothing is looked up on a disk.
struct PosixPath {
    /// `str(path)`: with no `.` parts, no doubled or trailing slash, and `.` for none.
    let text: String
    /// `path.name`
    let name: String

    init(_ path: String) {
        let scalars = Array(path.unicodeScalars)
        var root = ""
        var rest = scalars[...]
        if scalars.first == "/" {
            // Two slashes at the start are kept as two, and three or more are one.
            let two = scalars.count >= 2 && scalars[1] == "/" && !(scalars.count >= 3 && scalars[2] == "/")
            root = two ? "//" : "/"
            rest = scalars[(two ? 2 : 1)...]
        }
        let parts = rest.split(separator: "/").filter { !($0.count == 1 && $0.first == ".") }
            .map { String(String.UnicodeScalarView($0)) }
        let joined = root + parts.joined(separator: "/")
        text = joined.isEmpty ? "." : joined
        name = parts.last ?? ""
    }

    /// `path.suffix.lower()`: from the last point of the name on, when there is
    /// something before it and after it. `.csv` is a hidden file with no suffix.
    var suffix: String {
        let scalars = Array(name.unicodeScalars)
        guard let dot = scalars.lastIndex(of: "."), dot > 0, dot < scalars.count - 1 else { return "" }
        var out = String.UnicodeScalarView()
        for s in scalars[dot...] {
            out.append((0x41...0x5A).contains(s.value) ? Unicode.Scalar(s.value + 0x20)! : s)
        }
        return String(out)
    }
}

import Foundation

/// A made-up trip of the size the owner walks with: 24 places in 18 stops (six stops of two
/// co-located objects), three area labels, names of 30 to 45 characters, a title of about
/// 45, one route of 360 points and twelve park polygons. Stops 1, 2, 15, 16, 17 and 3, 4, 6
/// sit close together, so their pins overlap as real ones do. Invented coordinates near
/// -27.1, -109.4; no real itinerary.
enum RideFixture {
    static let title = "Invented island loop: coast, craters and caves"

    struct Place {
        let stop: Int, series: Int, id: Int, name: String, lat: Double, lon: Double, label: Bool
    }

    /// Stop number, then its places. Labels are area or event names, never alerts.
    static let places: [Place] = {
        var out: [Place] = []
        func add(_ stop: Int, _ name: String, _ lat: Double, _ lon: Double, label: Bool = false, pair: String? = nil) {
            out.append(Place(stop: stop, series: label ? 0 : 68, id: 7000 + stop * 10, name: name,
                             lat: lat, lon: lon, label: label))
            if let pair {
                out.append(Place(stop: stop, series: 41, id: 7000 + stop * 10 + 1, name: pair,
                                 lat: lat + 0.00004, lon: lon + 0.00003, label: false))
            }
        }
        // A cluster at the harbour: 1, 2, 15, 16, 17.
        add(1, "Harbour stone platform with five figures", -27.1510, -109.4300, pair: "Harbour petroglyph slab, north face")
        add(2, "Old fishermen's chapel and its bell", -27.1518, -109.4291)
        add(15, "Harbour lookout above the breakwater wall", -27.1502, -109.4309)
        add(16, "Market hall of the invented village", -27.1525, -109.4312, pair: "Carved doorway of the market hall")
        add(17, "Southern quay and the boat ramp steps", -27.1531, -109.4296)
        // A cluster inland: 3, 4, 6.
        add(3, "Crater rim trail, western viewpoint", -27.1320, -109.4010, pair: "Reed lake inside the western crater")
        add(4, "Quarry of unfinished figures, lower slope", -27.1326, -109.4002)
        add(5, "Inland festival ground (area label)", -27.1250, -109.3800, label: true)
        add(6, "Quarry of unfinished figures, upper slope", -27.1314, -109.3996, pair: "Quarry spring and stone basin")
        add(7, "Lava tube cave with two openings", -27.1180, -109.3600)
        add(8, "North beach with the restored platform", -27.0760, -109.3250, pair: "Palm grove behind the north beach")
        add(9, "Fortified ridge and the cliff path to it", -27.0900, -109.2900)
        add(10, "Eastern cape lighthouse and its keeper's house", -27.1100, -109.2550)
        add(11, "Coastal path along the eastern cliffs", -27.1300, -109.2700, label: true)
        add(12, "Sea arch below the eastern plateau", -27.1450, -109.2950)
        add(13, "Ceremonial village on the southern cliff", -27.1550, -109.3300, pair: "Bird-man carvings on the cliff boulders")
        add(14, "South coast caves and the hidden garden", -27.1580, -109.3700)
        add(18, "Evening market and dance hall (area label)", -27.1495, -109.4250, label: true)
        return out
    }()

    static func id(_ place: Place) -> String { "nm:\(place.series):\(place.id)" }
    /// A stop's id as the app forms it: its places' ids, sorted, joined by "+".
    static func stopID(_ stop: Int) -> String {
        places.filter { $0.stop == stop }.map(id).sorted().joined(separator: "+")
    }

    static var kml: String {
        var s = """
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>\(title)</name>
        <description>Made-up stops for the layout tests.</description>
        """
        for p in places {
            s += "<Placemark><name>\(p.stop). \(p.name)</name>"
            if p.label { s += "<styleUrl>#label</styleUrl>" }
            s += "<description>Invented object (серия \(p.series)), id \(p.id)\nостановка \(p.stop) из 18\n"
            s += "Access: an invented path from the road, about 200 m on foot.</description>"
            s += "<Point><coordinates>\(p.lon),\(p.lat),0</coordinates></Point></Placemark>\n"
        }
        // One route of 360 points around the island.
        let route = (0..<360).map { i -> String in
            let a = Double(i) / 359 * 2 * .pi
            return String(format: "%.5f,%.5f,0", -109.345 + 0.085 * cos(a), -27.118 + 0.036 * sin(a))
        }.joined(separator: " ")
        s += "<Placemark><name>Route</name><description>Invented loop road</description><LineString><coordinates>\(route)</coordinates></LineString></Placemark>\n"
        // Twelve park polygons.
        for k in 0..<12 {
            let a = Double(k) / 12 * 2 * .pi
            let cx = -109.345 + 0.07 * cos(a), cy = -27.118 + 0.028 * sin(a), r = 0.006
            var ring = (0..<6).map { j -> String in
                let b = Double(j) / 6 * 2 * .pi
                return String(format: "%.5f,%.5f,0", cx + r * cos(b), cy + r * 0.8 * sin(b))
            }
            ring.append(ring[0])
            s += "<Placemark><name>Park \(k + 1)</name><Polygon><outerBoundaryIs><LinearRing><coordinates>\(ring.joined(separator: " "))</coordinates></LinearRing></outerBoundaryIs></Polygon></Placemark>\n"
        }
        return s + "</Document></kml>"
    }

    /// The day key the app uses, `daysAgo` days before now, in the simulator's time zone.
    static func day(_ daysAgo: Int) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!)
    }

    /// A saved state: the trip's first day `daysAgo` days back, the given stops Done.
    static func state(firstDayDaysAgo daysAgo: Int, done: [Int]) -> String {
        let progress = done.map { "\"\(stopID($0))\":\"Done\"" }.joined(separator: ",")
        return "{\"firstDay\":\"\(day(daysAgo))\",\"progress\":{\(progress)},\"radius\":100,\"days\":{},\"notified\":[]}"
    }
}

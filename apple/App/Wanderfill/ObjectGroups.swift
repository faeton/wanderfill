// Series objects grouped when the map is zoomed out (the owner, 2026-12-09). The `series2`
// tiles thin out below z9 (a z4 view showed 31 of the 211 capitals), so their dots are
// shown from z9 only, and below it every object comes from the bundled
// `series-objects.bin` (swift/Sources/WanderGeo/Series/SeriesObjects.swift): its places,
// grouped by MapLibre, with a count and, once the profile's ticks are read, how many of
// them are ticked. The file has no names: a tap on a group zooms in, to where the tiles
// name each object.
import Foundation
import WanderGeo

enum ObjectGroups {
    /// When the file was made and how many objects it holds, for the map's attribution.
    struct Info: Sendable, Equatable {
        let made: String
        let count: Int
    }

    /// The downloaded file, else the bundled one (ObjectPlaces); nil when there is none.
    static func load() async -> (info: Info, points: [Point])? {
        await Task.detached(priority: .utility) { () -> (Info, [Point])? in
            guard let url = ObjectPlaces.currentURL()?.url,
                  let data = try? Data(contentsOf: url),
                  let file = try? SeriesObjects(decoding: [UInt8](data)) else { return nil }
            let points = file.objects.map {
                Point(id: $0.id, seriesID: $0.seriesID, lat: $0.lat, lon: $0.lon)
            }
            return (Info(made: file.made, count: points.count), points)
        }.value
    }

    /// Called when a new file is in place: the map reads it again.
    @MainActor static func forget() { MapPane.Coordinator.forgetGroups() }

    struct Point: Sendable { let id: Int; let seriesID: Int; let lat: Double; let lon: Double }

    /// The series that have objects on the map, from the bundled file. `series/get-list`
    /// leaves some of them out (Culinary Delights, 67, on 2026-12-09), so the ticks are read
    /// for these too.
    static func seriesOnMap() async -> Set<Int> {
        await Set((load()?.points ?? []).map(\.seriesID))
    }

    /// GeoJSON of every point, each with `ticked` 1 or 0, and `known` 1 when the ticks of
    /// its series have been read (0 makes every count of ticks around it unknown, not zero).
    /// `read` nil counts every series as read: only the debug `-fakeTicks` passes it.
    static func geoJSON(_ points: [Point], ticked: Set<Int>?, read: Set<Int>?) async -> Data {
        await Task.detached(priority: .utility) { () -> Data in
            var out = #"{"type":"FeatureCollection","features":["#
            out.reserveCapacity(points.count * 90)
            for (i, p) in points.enumerated() {
                if i > 0 { out += "," }
                let known = ticked != nil && read?.contains(p.seriesID) != false ? 1 : 0
                let t = ticked?.contains(p.id) == true ? 1 : 0
                out += #"{"type":"Feature","id":\#(p.id),"properties":{"ticked":\#(t),"known":\#(known)},"geometry":{"type":"Point","coordinates":[\#(p.lon),\#(p.lat)]}}"#
            }
            out += "]}"
            return Data(out.utf8)
        }.value
    }
}

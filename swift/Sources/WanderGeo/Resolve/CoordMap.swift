import Foundation
import WanderModel

/// The coordinate cache of the reporting commands: which region each coordinate was
/// placed in, and how (`load_coord_map`, `save_coord_map`, `valid_only`).
///
/// A file Swift wrote. It has Python's form, and Swift never reads Python's own cache as
/// its own (docs/swift-rebuild.md, section 6.1): the command line keeps them apart.
public enum CoordMap {
    /// `load_coord_map`: a cache in either shape it can be written in.
    ///
    /// The flat `{"lat,lon": id}` form is what `sweep` has always read. The richer form
    /// also keeps how each point was resolved: the difference between "you were in this
    /// region" and "you were within 12 km of it and the tile said so".
    ///
    /// A file can nest a value deeper than a thread's stack can let go of: it is read and
    /// let go of on `DeepStack`.
    public static func load(_ data: [UInt8]) throws(GeoError) -> [Resolution] {
        try DeepStack.run { () throws(GeoError) in try loadHere(data) }
    }

    private static func loadHere(_ data: [UInt8]) throws(GeoError) -> [Resolution] {
        guard let raw = try? JSONParser.parse(data) else {
            throw GeoError("the coordinate cache is not JSON")
        }
        guard case .object(let top) = raw else { return [] }
        let points: JSONObject
        switch top["points"] {
        case nil: points = top
        case .object(let o)?: points = o
        default: throw GeoError("the coordinate cache's points are not an object")
        }
        var out: [Resolution] = []
        var at: [GeoPoint: Int] = [:]
        for e in points.entries {
            guard let key = e.key.string else { continue }
            let parts = key.split(separator: ",", omittingEmptySubsequences: false)
            guard parts.count == 2, let lat = Convert.double(String(parts[0])),
                  let lon = Convert.double(String(parts[1])) else { continue }
            let made: Resolution
            if case .object(let v) = e.value {
                var region: Int?
                if let rid = v["region"], rid != .null {
                    guard let n = Convert.int(rid) else {
                        throw GeoError("the coordinate cache holds a region that is not a number")
                    }
                    region = n
                }
                var method = ResolutionMethod.geocoder
                if let m = v["method"] {
                    guard case .string(let s) = m else {
                        throw GeoError("the coordinate cache holds a method that is not text")
                    }
                    method = ResolutionMethod(rawValue: Py.text(s))
                }
                guard let distance = Convert.double(v["distance_deg"] ?? .double(0.0)) else {
                    throw GeoError("the coordinate cache holds a distance that is not a number")
                }
                made = Resolution(lat: lat, lon: lon, region: region, method: method,
                                  distanceDeg: distance)
            } else {
                // -1 is the geocoder's word for open water, and it is truthy. Read as a
                // region id, it claims travel to region minus one.
                var rid = 0
                let isNumberOrText: Bool
                switch e.value {
                case .int, .bool, .double, .string, .bigInt: isNumberOrText = true
                default: isNumberOrText = false
                }
                if isNumberOrText, !Py.str(e.value).trimmingCharacters(in: .whitespaces).isEmpty {
                    guard let n = Convert.int(e.value) else {
                        throw GeoError("the coordinate cache holds a region that is not a number")
                    }
                    rid = n
                }
                made = Resolution(lat: lat, lon: lon, region: rid > 0 ? rid : nil,
                                  method: rid > 0 ? .geocoder : .unresolved)
            }
            let p = GeoPoint(x: lon, y: lat)
            if let i = at[p] {
                out[i] = made
            } else {
                at[p] = out.count
                out.append(made)
            }
        }
        return out
    }

    /// `coord_map_params`: the resolver settings a cache was built with, empty if it
    /// never said. Read on `DeepStack`, as `load` is; what it gives back is the holder's.
    public static func params(_ data: [UInt8]) -> JSONValue {
        DeepStack.run { () in
            guard case .object(let top)? = try? JSONParser.parse(data) else { return .object(JSONObject()) }
            return top["params"] ?? .object(JSONObject())
        }
    }

    /// `valid_only`: drop region ids the live catalogue no longer has, so that the caller
    /// resolves those points again instead of inheriting a hole. A point resolved to
    /// nothing (ocean, mid-flight) is kept: that answer does not go stale. A `tileError`
    /// is dropped: it is not an answer.
    public static func validOnly(_ resolutions: [Resolution], catalogue: Set<Int>) -> [Resolution] {
        resolutions.filter { r in
            !r.unread && (r.region.map(catalogue.contains) ?? true)
        }
    }

    /// `save_coord_map`: the rich form, with the zoom and tolerance the entries were
    /// resolved at. A `tileError` is never written: the point is asked again next time.
    /// And nothing of `stale` is written.
    public static func encode(_ resolutions: [Resolution], params: JSONValue? = nil)
        throws(GeoError) -> [UInt8]
    {
        var points = JSONObject()
        let sorted = resolutions.sorted { ($0.lat, $0.lon) < ($1.lat, $1.lon) }
        for r in sorted where !r.unread {
            points["\(PythonFloat.repr(r.lat)),\(PythonFloat.repr(r.lon))"] = .object(JSONObject([
                ("region", r.region.map(JSONValue.int) ?? .null),
                ("method", .string(JSONString(r.method.rawValue))),
                ("distance_deg", .double(round6(r.distanceDeg))),
            ]))
        }
        var params = params ?? .object(JSONObject())
        if !Py.truthy(params) { params = .object(JSONObject()) }
        let body = JSONValue.object(JSONObject([
            ("version", .int(1)), ("params", params), ("points", .object(points)),
        ]))
        do {
            return try JSONWriter.encode(body, JSONDialect(indent: 0, ensureASCII: false))
        } catch {
            throw GeoError("the coordinate cache cannot be written: \(error)")
        }
    }

    /// `round(x, 6)`: to the nearest of six decimals as the exact value says, which is
    /// what printing it with six decimals and reading that back does.
    static func round6(_ x: Double) -> Double {
        guard x.isFinite else { return x }
        return Double(String(format: "%.6f", x)) ?? x
    }
}

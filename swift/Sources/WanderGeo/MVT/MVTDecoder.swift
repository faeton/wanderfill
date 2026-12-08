import SwiftProtobuf
import WanderModel

/// One decoded vector tile, as `mapbox_vector_tile.decode` gives it (version 2.2, its
/// defaults): the y axis counts up from the south edge, a feature is a GeoJSON-like
/// geometry in tile units with its properties.
///
/// The protobuf is read by swift-protobuf from the vendored `vector_tile.proto`. The
/// geometry commands are decoded here, as the Python library decodes them, quirks
/// included: which rings make one polygon is decided by the sign of their area, and a ring
/// of no area is dropped.
public struct MVTTile: Sendable, Equatable {
    public struct Layer: Sendable, Equatable {
        public let name: String
        public let extent: Int
        public let version: Int
        public let features: [Feature]
    }

    public struct Feature: Sendable, Equatable {
        public let geometry: Geometry
        /// Keys in the order of the feature's tags; a key given twice keeps its last value.
        public let properties: JSONObject
        public let id: UInt64
    }

    /// Coordinates in tile units, as whole numbers. They can lie outside 0...extent: a
    /// polygon is drawn past its tile's edge.
    public enum Geometry: Sendable, Equatable {
        case point([Int])
        case multiPoint([[Int]])
        case lineString([[Int]])
        case multiLineString([[[Int]]])
        case polygon([[[Int]]])
        case multiPolygon([[[[Int]]]])
    }

    /// By name, in the order each name first appears. Two layers of one name: the last.
    public let layers: [Layer]

    public subscript(name: String) -> Layer? { layers.first { $0.name == name } }
}

public enum MVT {
    /// `TileReader._parse`: the decoded tile; a tile of no layers for no bytes; `nil` for
    /// bytes that are not a tile. Some short strings decode, to no layer at all: a tile has
    /// one, so that is `nil` too. A portal's login page kept as a tile would be an empty
    /// patch of the map for good.
    public static func parse(_ data: [UInt8]) -> MVTTile? {
        if data.isEmpty { return MVTTile(layers: []) }
        guard let tile = try? decode(data), !tile.layers.isEmpty else { return nil }
        return tile
    }

    struct NotATile: Error {}

    static func decode(_ data: [UInt8]) throws -> MVTTile {
        let message = try VectorTile_tile(serializedBytes: data)
        var layers: [MVTTile.Layer] = []
        for layer in message.layers {
            var features: [MVTTile.Feature] = []
            for feature in layer.features {
                guard feature.tags.count % 2 == 0 else { throw NotATile() }
                var properties = JSONObject()
                var i = 0
                while i < feature.tags.count {
                    let key = Int(feature.tags[i]), value = Int(feature.tags[i + 1])
                    guard key < layer.keys.count, value < layer.values.count else { throw NotATile() }
                    properties[layer.keys[key]] = try property(layer.values[value])
                    i += 2
                }
                features.append(.init(
                    geometry: try geometry(feature.geometry, feature.type, extent: Int(layer.extent)),
                    properties: properties, id: feature.id))
            }
            let made = MVTTile.Layer(name: layer.name, extent: Int(layer.extent),
                                     version: Int(layer.version), features: features)
            if let at = layers.firstIndex(where: { $0.name == made.name }) {
                layers[at] = made
            } else {
                layers.append(made)
            }
        }
        return MVTTile(layers: layers)
    }

    /// `parse_value`: the first of these that is set, in this order.
    static func property(_ v: VectorTile_tile.value) throws -> JSONValue {
        if v.hasBoolValue { return .bool(v.boolValue) }
        if v.hasDoubleValue { return .double(v.doubleValue) }
        if v.hasFloatValue { return .double(Double(v.floatValue)) }
        if v.hasIntValue { return .int(Int(v.intValue)) }
        if v.hasSintValue { return .int(Int(v.sintValue)) }
        if v.hasStringValue { return .string(JSONString(v.stringValue)) }
        if v.hasUintValue {
            return v.uintValue <= UInt64(Int.max) ? .int(Int(v.uintValue)) : .bigInt(String(v.uintValue))
        }
        throw NotATile()
    }

    /// `parse_geometry`: the stream of commands (MoveTo 1, LineTo 2, ClosePath 7), each
    /// with a repeat count in the bits above its three, and zigzag deltas for parameters.
    static func geometry(_ geom: [UInt32], _ type: VectorTile_tile.GeomType, extent: Int)
        throws -> MVTTile.Geometry
    {
        let isPolygon = type == .polygon, isLine = type == .lineString
        var i = 0
        var coords: [[Int]] = []
        var parts: [[[Int]]] = []
        var dx = 0, dy = 0

        func closed(_ ring: [[Int]]) -> [[Int]] {
            guard let first = ring.first, first != ring.last else { return ring }
            return ring + [first]
        }

        while i != geom.count {
            let command = Int(geom[i] & 0x7), count = Int(geom[i] >> 3)
            i += 1
            if command == 7 {
                parts.append(isPolygon ? closed(coords) : coords)
                coords = []
            } else if command == 1 || command == 2 {
                if !coords.isEmpty, command == 1, isLine || isPolygon {
                    // A move with no close before it: the part ends here.
                    parts.append(isPolygon ? closed(coords) : coords)
                    coords = []
                }
                for _ in 0..<count {
                    guard i + 1 < geom.count else { throw NotATile() }
                    let x = zigzag(geom[i]) + dx, y = zigzag(geom[i + 1]) + dy
                    i += 2
                    dx = x
                    dy = y
                    coords.append([x, extent - y])  // the tile counts down, this counts up
                }
            }
        }

        switch type {
        case .point:
            return coords.count == 1 ? .point(coords[0]) : .multiPoint(coords)
        case .lineString:
            if parts.isEmpty { return .lineString(coords) }
            if !coords.isEmpty { parts.append(coords) }
            return parts.count == 1 ? .lineString(parts[0]) : .multiLineString(parts)
        case .polygon:
            if !coords.isEmpty { parts.append(coords) }
            var polygon: [[[Int]]] = []
            var polygons: [[[[Int]]]] = []
            var winding = 0
            for ring in parts {
                let sign = areaSign(ring)
                if sign == 0 { continue }
                if winding == 0 { winding = sign }
                if winding == sign {
                    if !polygon.isEmpty { polygons.append(polygon) }
                    polygon = [ring]
                } else {
                    polygon.append(ring)
                }
            }
            if !polygon.isEmpty { polygons.append(polygon) }
            return polygons.count == 1 ? .polygon(polygons[0]) : .multiPolygon(polygons)
        default:
            throw NotATile()  // "Unknown geometry type"
        }
    }

    static func zigzag(_ n: UInt32) -> Int { Int(n >> 1) ^ -Int(n & 1) }

    static func areaSign(_ ring: [[Int]]) -> Int {
        var a = 0
        for i in 0..<max(0, ring.count - 1) {
            a += ring[i][0] * ring[i + 1][1] - ring[i + 1][0] * ring[i][1]
        }
        return a < 0 ? -1 : (a > 0 ? 1 : 0)
    }
}

extension MVTTile {
    /// The tile as `mapbox_vector_tile.decode` returns it, for the conformance fixtures.
    package var json: JSONValue {
        func list(_ p: [Int]) -> JSONValue { .array(p.map(JSONValue.int)) }
        func ring(_ r: [[Int]]) -> JSONValue { .array(r.map(list)) }
        func rings(_ r: [[[Int]]]) -> JSONValue { .array(r.map(ring)) }
        var out = JSONObject()
        for layer in layers {
            let features: [JSONValue] = layer.features.map { f in
                let (type, coordinates): (String, JSONValue)
                switch f.geometry {
                case .point(let p): (type, coordinates) = ("Point", list(p))
                case .multiPoint(let p): (type, coordinates) = ("MultiPoint", ring(p))
                case .lineString(let l): (type, coordinates) = ("LineString", ring(l))
                case .multiLineString(let l): (type, coordinates) = ("MultiLineString", rings(l))
                case .polygon(let p): (type, coordinates) = ("Polygon", rings(p))
                case .multiPolygon(let p): (type, coordinates) = ("MultiPolygon", .array(p.map(rings)))
                }
                return .object(JSONObject([
                    ("geometry", .object(JSONObject([("type", .string(JSONString(type))),
                                                     ("coordinates", coordinates)]))),
                    ("properties", .object(f.properties)),
                    ("id", f.id <= UInt64(Int.max) ? .int(Int(f.id)) : .bigInt(String(f.id))),
                    ("type", .string(JSONString("Feature"))),
                ]))
            }
            out[layer.name] = .object(JSONObject([
                ("extent", .int(layer.extent)), ("version", .int(layer.version)),
                ("features", .array(features)), ("type", .string(JSONString("FeatureCollection"))),
            ]))
        }
        return .object(out)
    }
}

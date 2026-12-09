import WanderModel

/// Every object of every series with where it is: the one file the app bundles to group
/// objects at the zooms where the `series2` tiles no longer show them all.
///
/// Made by `SeriesHarvest` from the z9 tiles and written whole. It holds ids and
/// coordinates and nothing else: an object's name, its series' name and who has ticked it
/// stay on the tile server and on the profile. `made` is the day of the harvest, and what
/// the map has added or moved since then is not in here.
///
/// The bytes, all whole numbers little-endian, `varint` an unsigned LEB128:
///
///     "WFSO"            4 bytes
///     version           1 byte, 1
///     made              10 bytes, "2026-12-09" (UTC)
///     zoom              1 byte, the zoom the objects were read at
///     tiles read        varint
///     series            varint, how many
///     for each series, ids rising:
///         series id     varint
///         objects       varint, how many
///         for each object, ids rising:
///             id        varint, the difference from the object before it (the first: from 0)
///             latitude  4 bytes, signed, in 1e-7 degrees
///             longitude 4 bytes, signed, in 1e-7 degrees
///
/// 1e-7 degrees is a centimetre; a z9 tile places an object to about 20 m.
public struct SeriesObjects: Sendable, Equatable {
    public struct Object: Sendable, Hashable {
        /// The object's id: what a tick names, and what the profile's ticked lists hold.
        public let id: Int
        public let seriesID: Int
        public let latE7: Int32
        public let lonE7: Int32

        public var lat: Double { Double(latE7) / 1e7 }
        public var lon: Double { Double(lonE7) / 1e7 }

        public init(id: Int, seriesID: Int, latE7: Int32, lonE7: Int32) {
            self.id = id
            self.seriesID = seriesID
            self.latE7 = latE7
            self.lonE7 = lonE7
        }

        /// Nil for a coordinate that is not on the map.
        public init?(id: Int, seriesID: Int, lat: Double, lon: Double) {
            guard lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
            self.init(id: id, seriesID: seriesID,
                      latE7: Int32((lat * 1e7).rounded(.toNearestOrEven)),
                      lonE7: Int32((lon * 1e7).rounded(.toNearestOrEven)))
        }
    }

    public static let magic: [UInt8] = Array("WFSO".utf8)
    public static let version: UInt8 = 1

    /// The day the harvest was made, UTC, as `2026-12-09`.
    public let made: String
    public let zoom: Int
    /// How many tiles the harvest read to make this.
    public let tilesRead: Int
    /// By series, then by id. Each object of a series once.
    public let objects: [Object]

    /// Refuses a date that is not one, and an object that is in its series twice.
    public init(made: String, zoom: Int, tilesRead: Int, objects: [Object]) throws(GeoError) {
        guard Self.isDate(made) else { throw GeoError("the series objects' date is not YYYY-MM-DD") }
        guard (0...255).contains(zoom), tilesRead >= 0 else {
            throw GeoError("the series objects' zoom or tile count is not a count")
        }
        let sorted = objects.sorted { ($0.seriesID, $0.id) < ($1.seriesID, $1.id) }
        for (a, b) in zip(sorted, sorted.dropFirst()) where a.seriesID == b.seriesID && a.id == b.id {
            throw GeoError("object \(a.id) is in series \(a.seriesID) twice")
        }
        let ids = 0...Int(Int32.max)
        guard sorted.allSatisfy({ ids.contains($0.id) && ids.contains($0.seriesID) }),
              tilesRead <= Int(Int32.max)
        else { throw GeoError("a series object with an id that is not one") }
        self.made = made
        self.zoom = zoom
        self.tilesRead = tilesRead
        self.objects = sorted
    }

    /// How many objects each series has here.
    public var counts: [Int: Int] {
        var out: [Int: Int] = [:]
        for o in objects { out[o.seriesID, default: 0] += 1 }
        return out
    }

    static func isDate(_ text: String) -> Bool {
        let b = Array(text.utf8)
        guard b.count == 10, b[4] == 0x2D, b[7] == 0x2D else { return false }
        return b.indices.allSatisfy { $0 == 4 || $0 == 7 || (0x30...0x39).contains(b[$0]) }
    }

    // -- bytes ----------------------------------------------------------------------------

    public func encoded() -> [UInt8] {
        var out = Self.magic + [Self.version] + Array(made.utf8) + [UInt8(zoom)]
        Self.put(UInt64(tilesRead), &out)
        var groups: [(series: Int, range: Range<Int>)] = []
        var start = 0
        for i in objects.indices where i + 1 == objects.count
            || objects[i + 1].seriesID != objects[i].seriesID {
            groups.append((objects[i].seriesID, start..<i + 1))
            start = i + 1
        }
        Self.put(UInt64(groups.count), &out)
        out.reserveCapacity(out.count + objects.count * 11)
        for group in groups {
            Self.put(UInt64(group.series), &out)
            Self.put(UInt64(group.range.count), &out)
            var before = 0
            for o in objects[group.range] {
                Self.put(UInt64(o.id - before), &out)
                before = o.id
                for v in [o.latE7, o.lonE7] {
                    let u = UInt32(bitPattern: v)
                    out.append(contentsOf: [UInt8(u & 0xFF), UInt8(u >> 8 & 0xFF),
                                            UInt8(u >> 16 & 0xFF), UInt8(u >> 24)])
                }
            }
        }
        return out
    }

    /// The file back. Anything that is not exactly one such file is an error: a file cut
    /// short read as "fewer objects" would be groups with the wrong totals on the map.
    public init(decoding bytes: [UInt8]) throws(GeoError) {
        var at = 0
        func short() -> GeoError { GeoError("the series objects file ends early") }
        func byte() throws(GeoError) -> UInt8 {
            guard at < bytes.count else { throw short() }
            at += 1
            return bytes[at - 1]
        }
        func varint() throws(GeoError) -> Int {
            var value: UInt64 = 0
            var shift: UInt64 = 0
            while true {
                let b = try byte()
                guard shift < 63 else { throw GeoError("the series objects file holds a number too large") }
                value |= UInt64(b & 0x7F) << shift
                if b & 0x80 == 0 { break }
                shift += 7
            }
            guard value <= UInt64(Int32.max) else {
                throw GeoError("the series objects file holds a number too large")
            }
            return Int(value)
        }
        func fixed() throws(GeoError) -> Int32 {
            guard at + 4 <= bytes.count else { throw short() }
            let u = UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8
                | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
            at += 4
            return Int32(bitPattern: u)
        }

        guard bytes.count >= 16, Array(bytes[0..<4]) == Self.magic else {
            throw GeoError("not a series objects file")
        }
        guard bytes[4] == Self.version else {
            throw GeoError("a series objects file of version \(bytes[4]); this reads version \(Self.version)")
        }
        guard let made = String(bytes: bytes[5..<15], encoding: .utf8), Self.isDate(made) else {
            throw GeoError("the series objects' date is not YYYY-MM-DD")
        }
        at = 15
        let zoom = Int(try byte())
        let tilesRead = try varint()
        let groups = try varint()
        var objects: [Object] = []
        var seriesBefore = -1
        for _ in 0..<groups {
            let series = try varint(), count = try varint()
            guard series > seriesBefore, count > 0 else {
                throw GeoError("the series objects file's series are not in order")
            }
            seriesBefore = series
            // Nine bytes an object at the least: a count that the file cannot hold is not
            // room to reserve.
            guard count <= (bytes.count - at) / 9 else { throw short() }
            var id = 0
            for n in 0..<count {
                let step = try varint()
                guard n == 0 || step > 0, id <= Int(Int32.max) - step else {
                    throw GeoError("the series objects file's ids are not in order")
                }
                id += step
                let lat = try fixed(), lon = try fixed()
                guard abs(Int(lat)) <= 900_000_000, abs(Int(lon)) <= 1_800_000_000 else {
                    throw GeoError("the series objects file holds a place that is not on the map")
                }
                objects.append(Object(id: id, seriesID: series, latE7: lat, lonE7: lon))
            }
        }
        guard at == bytes.count else { throw GeoError("the series objects file has bytes after its end") }
        self.made = made
        self.zoom = zoom
        self.tilesRead = tilesRead
        self.objects = objects
    }

    private static func put(_ value: UInt64, _ out: inout [UInt8]) {
        var v = value
        while v >= 0x80 {
            out.append(UInt8(v & 0x7F) | 0x80)
            v >>= 7
        }
        out.append(UInt8(v))
    }
}

/// So that what asks where objects are (`RegionGeometry.objects`) takes the bundled ones
/// as it takes a tile's.
extension SeriesObjects.Object: PlacedObject {}

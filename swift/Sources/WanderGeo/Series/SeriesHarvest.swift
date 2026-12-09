import WanderModel

/// Every object of every series, read from the `series2` tiles of the whole map.
///
/// The layer shows all its objects at z9 and does not below z6 (docs/nomadmania-api.md,
/// "Tiles"): at z5 a lone object can be gone from a tile that still has others, and from
/// a tile that then has none. So the map is read twice. The `guide` zoom is read whole,
/// 4,096 tiles at z6, and it says where objects are. The `fine` zoom, z9, is read only
/// where the guide shows an object, and its tiles are what the objects are taken from.
///
/// That the guide shows everything is measured and not promised, so each harvest checks
/// it on itself, both ways and by id:
///
/// - `notAtGuide`: objects a z9 tile shows that no guide tile did. Any at all means the
///   guide zoom is thinned too, and a tile it showed as empty may not be.
/// - `notFound`: objects the guide showed that are in no z9 tile where they should be.
///
/// A tile that got no answer is in `failed` and is not an empty tile (R8). With any of the
/// three the harvest is not `complete`, and what it holds is not every object.
///
/// Nothing here needs the token: the tiles are public.
public struct SeriesHarvest: Sendable, Equatable {
    /// What was read at one zoom.
    public struct Level: Sendable, Equatable {
        public let zoom: Int
        /// Tiles asked for, the absent and the failed included.
        public let read: Int
        public let withObjects: Int
        /// Tiles that got no answer after two tries, in order.
        public let failed: [TileKey]
    }

    public static let layer = "series2"

    /// By series, then by id.
    public let objects: [SeriesObjects.Object]
    public let guide: Level
    public let fine: Level
    /// Ids, rising.
    public let notAtGuide: [Int]
    public let notFound: [Int]

    public var tilesRead: Int { guide.read + fine.read }
    public var failed: [TileKey] { guide.failed + fine.failed }
    public var complete: Bool { failed.isEmpty && notAtGuide.isEmpty && notFound.isEmpty }

    /// One object of one series. No id was in two series when that was measured, which is
    /// a measurement and not a rule of the site.
    struct Key: Hashable, Comparable {
        let series: Int
        let id: Int
        static func < (a: Key, b: Key) -> Bool { (a.series, a.id) < (b.series, b.id) }
    }

    /// Reads the map. `jobs` tiles are asked for at a time; `progress` hears a label, how
    /// many tiles of that pass are done, and how many it has.
    ///
    /// The reader's cache is where a second run finds the tiles of the first, so one that
    /// had failures is cheap to run again. A cache from another day gives that day's
    /// objects: hand each harvest a directory of its own.
    public static func run(reader: TileReader, guideZoom: Int = 6, zoom: Int = 9, jobs: Int = 4,
                           progress: (@Sendable (String, Int, Int) -> Void)? = nil)
        async throws(GeoError) -> SeriesHarvest
    {
        guard (0...12).contains(guideZoom), guideZoom <= zoom, zoom <= 17 else {
            throw GeoError("a harvest's guide zoom is 0 to 12 and not above its zoom")
        }
        let side = 1 << guideZoom
        var guideKeys: [TileKey] = []
        guideKeys.reserveCapacity(side * side)
        for x in 0..<side { for y in 0..<side { guideKeys.append(TileKey(layer, guideZoom, x, y)) } }

        var shown = Set<Key>()
        var wanted = Set<TileKey>()
        var guideFailed: [TileKey] = [], guideWithObjects = 0
        for tile in try await read(guideKeys, reader, jobs, "\(layer) z\(guideZoom)", progress) {
            if tile.failed { guideFailed.append(tile.key) }
            if !tile.features.isEmpty { guideWithObjects += 1 }
            for f in tile.features {
                shown.insert(Key(series: f.seriesID, id: f.id))
                // A guide tile places an object to one of its units, so the tile beside is
                // read too where the object is within a unit of the edge.
                wanted.formUnion(tiles(of: f, in: tile.key, at: zoom, margin: 1))
            }
        }

        var found: [Key: SeriesObjects.Object] = [:]
        var past = Set<Key>()  // seen past the edge of a tile, where it does not belong
        var done = Set<TileKey>()
        var fineFailed: [TileKey] = [], fineWithObjects = 0
        var pass = 1
        while !wanted.isEmpty {
            let batch = wanted.sorted(by: order)
            done.formUnion(batch)
            wanted = []
            let label = "\(layer) z\(zoom)" + (pass > 1 ? " (pass \(pass))" : "")
            for tile in try await read(batch, reader, jobs, label, progress) {
                if tile.failed { fineFailed.append(tile.key) }
                if !tile.features.isEmpty { fineWithObjects += 1 }
                for f in tile.features {
                    let key = Key(series: f.seriesID, id: f.id)
                    // An object is taken from the one tile it is inside. Seen past an edge,
                    // it says which tile that is, and that tile is read if it was not.
                    let home = tiles(of: f, in: tile.key, at: zoom, margin: 0).first ?? tile.key
                    guard home == tile.key else {
                        past.insert(key)
                        if !done.contains(home) { wanted.insert(home) }
                        continue
                    }
                    let at = f.place(x: tile.key.x, y: tile.key.y, z: zoom)
                    guard let object = SeriesObjects.Object(id: f.id, seriesID: f.seriesID,
                                                            lat: at.lat, lon: at.lon)
                    else { throw GeoError("series object \(f.id) is not on the map") }
                    found[key] = object
                }
            }
            pass += 1
        }

        let keys = Set(found.keys)
        return SeriesHarvest(
            objects: found.keys.sorted().compactMap { found[$0] },
            guide: Level(zoom: guideZoom, read: guideKeys.count, withObjects: guideWithObjects,
                         failed: guideFailed.sorted(by: order)),
            fine: Level(zoom: zoom, read: done.count, withObjects: fineWithObjects,
                        failed: fineFailed.sorted(by: order)),
            notAtGuide: keys.subtracting(shown).sorted().map(\.id),
            notFound: shown.union(past).subtracting(keys).sorted().map(\.id))
    }

    // -- tiles ----------------------------------------------------------------------------

    private struct Read: Sendable {
        let key: TileKey
        var features: [MVTTile.SeriesFeature] = []
        var failed = false
        var error: GeoError?
    }

    /// The tiles of `keys`, `jobs` at a time, in the order they arrive.
    private static func read(_ keys: [TileKey], _ reader: TileReader, _ jobs: Int, _ label: String,
                             _ progress: (@Sendable (String, Int, Int) -> Void)?)
        async throws(GeoError) -> [Read]
    {
        let all: [Read] = await withTaskGroup(of: Read.self) { group in
            var out: [Read] = []
            out.reserveCapacity(keys.count)
            var next = keys.makeIterator()
            func add() {
                guard let key = next.next() else { return }
                group.addTask { await one(key, reader) }
            }
            for _ in 0..<max(1, jobs) { add() }
            while let tile = await group.next() {
                out.append(tile)
                progress?(label, out.count, keys.count)
                add()
            }
            return out
        }
        if let error = all.lazy.compactMap(\.error).first { throw error }
        return all
    }

    /// One tile, asked for a second time if the first got no answer: the reader allows two.
    private static func one(_ key: TileKey, _ reader: TileReader) async -> Read {
        var tile = await reader.decode(key)
        if await reader.isFailed(key) { tile = await reader.decode(key) }
        if await reader.isFailed(key) { return Read(key: key, failed: true) }
        do throws(GeoError) {
            return Read(key: key, features: try tile.seriesFeatures())
        } catch {
            return Read(key: key, error: error)
        }
    }

    /// The tiles of `zoom` that hold a feature of `tile`, or come within `margin` of the
    /// feature's units of it. With no margin that is one tile, the one the feature is
    /// inside, or none where it lies north or south of the map.
    ///
    /// Across the antimeridian the map goes on: column -1 is the last one.
    static func tiles(of f: MVTTile.SeriesFeature, in tile: TileKey, at zoom: Int, margin: Double)
        -> [TileKey]
    {
        let extent = Double(f.extent), scale = Double(1 << (zoom - tile.z)), n = 1 << zoom
        // From the north-west corner of the map, in tiles of the feature's own zoom.
        let fx = Double(tile.x) + Double(f.x) / extent
        let fy = Double(tile.y) + (extent - Double(f.y)) / extent
        let m = margin / extent
        func column(_ v: Double) -> Int { Int((v * scale).rounded(.down)) }
        var out: [TileKey] = []
        for x in column(fx - m)...column(fx + m) {
            for y in column(fy - m)...column(fy + m) where (0..<n).contains(y) {
                let key = TileKey(tile.layer, zoom, ((x % n) + n) % n, y)
                if !out.contains(key) { out.append(key) }
            }
        }
        return out
    }

    private static func order(_ a: TileKey, _ b: TileKey) -> Bool { (a.z, a.x, a.y) < (b.z, b.x, b.y) }
}

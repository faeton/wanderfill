import Foundation
import WanderModel
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One tile of one layer.
public struct TileKey: Sendable, Hashable, CustomStringConvertible {
    public let layer: String
    public let z: Int
    public let x: Int
    public let y: Int

    public init(_ layer: String, _ z: Int, _ x: Int, _ y: Int) {
        self.layer = layer
        self.z = z
        self.x = x
        self.y = y
    }

    public var description: String { "\(layer)/\(z)/\(x)/\(y)" }
}

/// What the tile server said to one request.
public enum TileAnswer: Sendable, Equatable {
    /// A status and a body. A redirect has been followed by then: a tile carries no token.
    case response(status: Int, body: [UInt8])
    /// No answer: a timeout, no route, no name.
    case failed
}

/// Where tiles come from. The live one is `URLSessionTileWire`; a test's answers from a
/// script.
public protocol TileWire: Sendable {
    func get(_ key: TileKey) async -> TileAnswer
}

/// What `TileReader` hands the resolver: the shapes of a tile, and whether that tile
/// could not be read. Both at once, so that nobody can take the first for an answer
/// without looking at the second.
public protocol TileSource: Sendable {
    func shapes(_ key: TileKey) async -> (shapes: [TileShape], failed: Bool)
}

/// The public tile server (`geo/tiles.py`): no token, and it is the only place that has
/// the current region polygons, every DARE area, and every series object's coordinates.
public struct URLSessionTileWire: TileWire {
    public static let base = "https://maps.nomadmania.travel/tiles"
    public let timeout: Double

    public init(timeout: Double = 30.0) { self.timeout = timeout }

    /// No cookies and nothing kept between runs but the reader's own files: a tile request
    /// already says which part of the map is being looked at, and that is enough.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    public func get(_ key: TileKey) async -> TileAnswer {
        guard let url = URL(string: "\(Self.base)/\(key.layer)/\(key.z)/\(key.x)/\(key.y).pbf") else {
            return .failed
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(Wanderfill.userAgent, forHTTPHeaderField: "User-Agent")
        return await withCheckedContinuation { done in
            Self.session.dataTask(with: request) { data, response, error in
                guard error == nil, let http = response as? HTTPURLResponse else {
                    done.resume(returning: .failed)
                    return
                }
                done.resume(returning: .response(status: http.statusCode,
                                                 body: [UInt8](data ?? Data())))
            }.resume()
        }
    }
}

/// Fetches and decodes tiles, with a cache on disk (`TileReader`).
///
/// Most tiles do not exist: the sea is a 404. A request that got no answer looks the same
/// from the outside and must not, so `failed` holds every tile whose last read was a
/// network error, a status other than 204, 404 or 410, or a body that is not a tile. No
/// polygons from a tile in there is not "no polygons there" (R8).
///
/// Nothing from here is redistributed. The polygons are NomadMania's: fetched at run time
/// and kept in the owner's own directory.
public actor TileReader: TileSource {
    /// A dead network costs a timeout for each request, so a tile gets two tries and is
    /// then known to have failed for as long as this reader lives.
    public static let maxTries = 2

    public let cacheDirectory: String
    private let wire: any TileWire
    private let memoSize: Int
    public private(set) var failed: Set<TileKey> = []
    private var failures: [TileKey: Int] = [:]
    private var memo: [TileKey: [TileShape]] = [:]
    private var memoOrder: [TileKey] = []
    private var loading: [TileKey: Task<Loaded, Never>] = [:]

    public struct Loaded: Sendable {
        public let bytes: [UInt8]
        public let tile: MVTTile
    }

    public init(cacheDirectory: String, wire: any TileWire = URLSessionTileWire(), memo: Int = 256) {
        self.cacheDirectory = cacheDirectory
        self.wire = wire
        memoSize = memo
    }

    /// Where tiles are kept unless a caller says otherwise. Not Python's directory: Swift
    /// never reads a Python cache as its own (docs/swift-rebuild.md, section 6.1).
    public static var defaultCacheDirectory: String {
        NSHomeDirectory() + "/.cache/wanderfill/tiles-swift"
    }

    public func isFailed(_ key: TileKey) -> Bool { failed.contains(key) }

    /// The tile's bytes. Empty for an absent tile, and for one in `failed`.
    public func raw(_ key: TileKey) async -> [UInt8] { await load(key).bytes }

    /// The tile's layers. None for an absent tile, and for one in `failed`.
    public func decode(_ key: TileKey) async -> MVTTile { await load(key).tile }

    private func path(_ key: TileKey) -> String {
        "\(cacheDirectory)/\(key.layer)/\(key.z)/\(key.x)/\(key.y).pbf"
    }

    /// `_load`: bytes and layers, with `failed` brought up to date. One load of a tile at
    /// a time: a second caller waits for the first one's answer.
    public func load(_ key: TileKey) async -> Loaded {
        if let running = loading[key] { return await running.value }
        let task = Task { await self.loadNow(key) }
        loading[key] = task
        let out = await task.value
        loading[key] = nil
        return out
    }

    private func loadNow(_ key: TileKey) async -> Loaded {
        let empty = Loaded(bytes: [], tile: MVTTile(layers: []))
        guard key.z >= 0, key.z < 62, key.x >= 0, key.y >= 0, key.x < 1 << key.z, key.y < 1 << key.z
        else {
            // Off the edge of the map. There is no such tile, whatever the server would
            // call it: a 400 here must not read as a failure, or every point beside the
            // antimeridian is unreadable for good.
            return empty
        }
        let path = path(key)
        if let data = FileManager.default.contents(atPath: path) {
            let bytes = [UInt8](data)
            if let tile = MVT.parse(bytes) {
                succeeded(key)
                return Loaded(bytes: bytes, tile: tile)
            }
            // Nothing that does not decode is kept. One already on disk is removed, counts
            // as this tile's first failure, and so is asked for once more.
            try? FileManager.default.removeItem(atPath: path)
            failures[key, default: 0] += 1
        }
        if failures[key, default: 0] < Self.maxTries {
            if let bytes = Self.read(await wire.get(key)), let tile = MVT.parse(bytes) {
                Self.write(bytes, to: path)
                succeeded(key)
                return Loaded(bytes: bytes, tile: tile)
            }
            failures[key, default: 0] += 1
        }
        failed.insert(key)
        return empty
    }

    private func succeeded(_ key: TileKey) {
        failed.remove(key)
        failures[key] = nil
    }

    /// `_fetch`: the tile's bytes; none for a tile the server says is not there (204, 404,
    /// 410, an ordinary thing: most of the planet is empty); `nil` for no answer. A
    /// timeout, a 500 or a rate limit is about the network and not about the map: read as
    /// "no polygons here", it hands the point to whichever neighbour has some.
    ///
    /// Gzip is undone by the magic bytes, never by a header.
    public static func read(_ answer: TileAnswer) -> [UInt8]? {
        guard case let .response(status, body) = answer else { return nil }
        if status == 204 || status == 404 || status == 410 { return [] }
        guard (200..<300).contains(status) else { return nil }
        return try? Gzip.inflateIfGzip(body)
    }

    /// Whole or not at all: a half-written tile is a decode error later.
    private static func write(_ bytes: [UInt8], to path: String) {
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let part = path + ".\(ProcessInfo.processInfo.processIdentifier).part"
        guard FileManager.default.createFile(atPath: part, contents: Data(bytes)) else { return }
        if rename(part, path) != 0 { unlink(part) }
    }

    /// `shapes`: the tile's features in degrees, kept in memory for the next caller.
    /// Resolving a photo library asks about tens of thousands of coordinates that fall in
    /// a couple of thousand tiles; what costs the time is decoding, once for each
    /// coordinate. A failed tile is not kept: the next caller asks again, up to
    /// `maxTries`, and does not inherit "no polygons".
    public func shapes(_ key: TileKey) async -> (shapes: [TileShape], failed: Bool) {
        if let hit = memo[key] {
            memoOrder.removeAll { $0 == key }
            memoOrder.append(key)
            return (hit, failed.contains(key))
        }
        let made = await load(key).tile.shapes(x: key.x, y: key.y, z: key.z)
        if failed.contains(key) { return (made, true) }
        memo[key] = made
        memoOrder.append(key)
        while memoOrder.count > memoSize { memo[memoOrder.removeFirst()] = nil }
        return (made, false)
    }

    /// Every series object in one tile of the `series2` layer. A tile in `failed` gives
    /// none: a harvest with any is incomplete.
    public func seriesPoints(z: Int, x: Int, y: Int) async throws(GeoError) -> [SeriesPoint] {
        try await load(TileKey("series2", z, x, y)).tile.seriesPoints(x: x, y: y, z: z)
    }
}

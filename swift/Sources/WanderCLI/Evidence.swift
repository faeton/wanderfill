import Foundation
import WanderGeo
import WanderModel
import WanderPhotosLibrary
import WanderRead
import WanderReview

/// `wanderfill evidence` (`cli/reports.py`, `cmd_evidence`): the photo library indexed
/// against the profile, for verification day. Read-only on both sides: it reads what the
/// owner claims and what the library can prove, and writes only local files.
///
/// The library is read through a `PhotoSource`. On a Mac that is the Photos database
/// (`PhotosLibrarySource`, in WanderPhotosLibrary); on a platform without SQLite there is
/// none, and the command refuses rather than reading nothing.
struct EvidenceOptions {
    var out = "evidence"
    var library: String
    var since: Day?
    var until: Day?
    var cache: String
    var exhibits = 5
    var rules = EvidenceRules.standard
    var smallRegionKm = Evidence.smallRegionKm
    var zoom = 10
    var tolerance = 0.30
    var documents: String?
    var checkDates = false
    var copy = false
    var noResolve = false
    var refresh = false
    /// `params` of the dossier: what the command was given, as Python writes them.
    var sinceText: String?
    var untilText: String?
}

enum EvidenceRun {
    static func run(_ o: EvidenceOptions, reads: CachedReads, source: any PhotoSource, tiles: any TileSource,
                    console: Console) async throws(ReadError) -> Int32
    {
        if o.exhibits < 1 {
            console.err("--exhibits must be at least 1: a dossier with no exhibits proves nothing")
            return 1
        }
        let account = try await reads.live.accountID()
        console.err("account \(account): reading catalogue and claimed regions...")
        var catalogue = try await reads.regions()
        // As Python reads it (`visited_region_ids()`, not strict): a reply without its list
        // is no region claimed. The owner's call whether `evidence` reads it strictly, as
        // `export` does since 2026-12-09 (docs/swift-rebuild.md).
        let claimed = Set(try await reads.live.visitedRegionIDsLoose().compactMap { v -> Int? in
            if case .int(let n) = v { return n } else { return nil }
        })

        console.err("reading \(o.library)...")
        let assets: [PhotoAsset]
        do {
            assets = try await source.assets(in: PhotoWindow(since: o.since, until: o.until), origins: nil)
        } catch {
            console.err("error: \(error.description)")
            return 2
        }
        if assets.isEmpty {
            console.err("no geotagged photos in that library or date range")
            return 1
        }
        var seen = Set<CoordKey>()
        var coords: [CoordKey] = []
        for a in assets where seen.insert(a.key).inserted { coords.append(a.key) }
        coords.sort { ($0.lat, $0.lon) < ($1.lat, $1.lon) }
        console.err("\(grouped(assets.count)) photos, \(grouped(coords.count)) distinct coordinates")

        let known: [CoordKey: Resolution]
        do {
            (known, catalogue) = try await CoordResolution.resolve(
                coords, catalogue: catalogue, reads: reads, tiles: tiles, cachePath: o.cache, zoom: o.zoom,
                tolerance: o.tolerance, noResolve: o.noResolve, refresh: o.refresh, console: console)
        } catch let e as ReadError {
            throw e
        } catch {
            console.err("error: \(error)")
            return 2
        }

        var shotsByRegion: [Int: [EvidenceShot]] = [:]
        var unplaced = 0, unread = 0
        for a in assets {
            guard let r = known[a.key], let region = r.region else {
                unplaced += 1
                // Absent from a --no-resolve run is not open water either.
                if known[a.key].map({ $0.unread }) ?? true { unread += 1 }
                continue
            }
            shotsByRegion[region, default: []].append(
                EvidenceShot(a, region: region, nearBoundary: !r.confident, distanceDeg: r.distanceDeg))
        }

        var visits: [Int: [VisitWindow]] = [:]
        if o.checkDates {
            let targets = shotsByRegion.keys.filter { claimed.contains($0) }.sorted()
            console.err("reading visit dates for \(targets.count) regions...")
            // Live, not cached: a date moved within a year is what the cache cannot see.
            for (region, rows) in try await reads.live.visitsForRegions(targets) {
                visits[region] = rows.compactMap(window)
            }
        }

        // Which regions are too small to walk a kilometre across: only those whose photos
        // are clustered already can need the answer.
        var candidates: [Int: (lat: Double, lon: Double)] = [:]
        for (rid, shots) in shotsByRegion {
            let inside = Evidence.gradable(shots)
            if !inside.isEmpty, Evidence.diameterKm(inside) < o.rules.spreadKm {
                candidates[rid] = (inside[0].asset.lat, inside[0].asset.lon)
            }
        }
        var small = Set<Int>()
        var tilesUnread = 0
        if !candidates.isEmpty && !o.noResolve {
            console.err("measuring \(candidates.count) tightly-clustered regions...")
            let counting = FailureCounting(tiles)
            do {
                small = try await RegionExtent.small(counting, candidates: candidates, thresholdKm: o.smallRegionKm)
            } catch {
                console.err("error: \(error)")
                return 2
            }
            tilesUnread = counting.failed
            if tilesUnread > 0 {
                console.err("  \(tilesUnread) map tile\(tilesUnread != 1 ? "s" : "") could not be read; a region "
                    + "measured across one is graded as not small. Re-running retries them.")
            }
            if !small.isEmpty {
                // `str(catalogue.get(r, {}).get("name", r))[:28]`: the id where there is no name.
                let names = small.sorted().map { rid in
                    String((catalogue.contains { $0.id == rid } ? name(catalogue, rid) : String(rid)).prefix(28))
                }
                console.err("  \(small.count) are genuinely too small to cross: " + names.joined(separator: ", "))
            }
        }

        let documents = o.documents.map(Evidence.collectDocuments) ?? [:]
        if !documents.isEmpty {
            console.err("indexed \(documents.values.map(\.count).reduce(0, +)) filed documents across "
                + "\(documents.count) regions")
        }

        var names: [Int: String] = [:]
        for (id, _) in catalogue { names[id] = name(catalogue, id) }
        let params = JSONObject([
            ("since", o.sinceText.map { .string(JSONString($0)) } ?? .null),
            ("until", o.untilText.map { .string(JSONString($0)) } ?? .null),
            ("zoom", .int(o.zoom)), ("tolerance_deg", .double(o.tolerance)), ("exhibits", .int(o.exhibits)),
            ("checked_dates", .bool(o.checkDates)),
        ])
        let dossier = Evidence.build(
            shotsByRegion, names: names, claimed: Set(claimed), account: account, library: o.library,
            exhibits: o.exhibits, visits: visits, documents: documents, rules: o.rules, small: small,
            assetsSeen: assets.count, assetsUnplaced: unplaced, assetsUnread: unread, tilesUnread: tilesUnread,
            params: params, generated: now())

        let out = URL(fileURLWithPath: o.out)
        let script = out.appendingPathComponent("export-from-photos.applescript").path
        do {
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            try write(dossier.markdown(), to: out.appendingPathComponent("index.md").path)
            let json = try JSONWriter.encode(dossier.json(), JSONDialect(indent: 1, ensureASCII: false))
            try Data(json).write(to: out.appendingPathComponent("evidence.json"))
            try write(dossier.appleScript(destination: Evidence.pathText(out.appendingPathComponent("files").path)),
                      to: script)
        } catch {
            console.err("error: \(o.out): \(error)")
            return 2
        }

        var copied = 0
        if o.copy {
            for r in dossier.regions where !r.exhibits.isEmpty {
                let folder = out.appendingPathComponent("files")
                    .appendingPathComponent(String(format: "%04d", r.region) + "-" + Evidence.slug(r.name))
                for s in r.exhibits {
                    let origin = Dossier.originalPath(s.asset, o.library)
                    guard FileManager.default.fileExists(atPath: origin) else { continue }
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let suffix = URL(fileURLWithPath: origin).pathExtension
                    let dest = folder.appendingPathComponent(
                        "\(s.date)-\(s.asset.id.prefix(8))" + (suffix.isEmpty ? "" : "." + suffix))
                    if !FileManager.default.fileExists(atPath: dest.path) {
                        try? FileManager.default.copyItem(atPath: origin, toPath: dest.path)
                    }
                    copied += 1
                }
            }
        }

        let counts = dossier.counts()
        let p = dossier.projection()
        let missing = dossier.regions.flatMap(\.exhibits).filter { !dossier.onDisk($0.asset) }.count
        console.out("\nwrote \(o.out)/index.md and evidence.json")
        if copied > 0 { console.out("copied \(copied) originals into \(o.out)/files") }
        console.out("\nclaimed regions \(dossier.claimed.count): \(counts[.strong] ?? 0) strong, "
            + "\(counts[.serial] ?? 0) serial, \(counts[.thin] ?? 0) thin, \(counts[.none] ?? 0) with nothing")
        if unread > 0 {
            console.out("\(unread) photo\(unread != 1 ? "s" : "") could not be read against the map and are in none "
                + "of these counts. Re-running (without --no-resolve) retries them.")
        }
        console.out("if they drew \(p.sample) regions: ~\(p.even) photo-backed on an even draw, ~\(p.weighted) if it "
            + "leans to your thinnest half (they ask for \(p.needed))")
        if p.excludedDateConflict > 0 {
            console.out("  \(p.excludedDateConflict) region(s) excluded from both: their photos contradict the dates "
                + "on the profile")
        }
        if !dossier.unclaimedWithEvidence.isEmpty {
            console.out("\(dossier.unclaimedWithEvidence.count) regions have photos but no visit on the profile — see "
                + "the dossier, then plan them properly")
        }
        if missing > 0 {
            console.out("\(missing) exhibits are in iCloud rather than on this disk. Run:\n  osascript \(script)")
        }
        console.out("\nThis wrote nothing to NomadMania. Nothing here is a claim — it is an index of what you can "
            + "already back up.")
        return 0
    }

    /// `_visit_window`: a visit's dates as real days, a bare year widened to the whole year;
    /// nil for a visit with an end not dated, which cannot disagree with a photo.
    static func window(_ v: Visit) -> VisitWindow? {
        let lo: Day, hi: Day
        switch v.from {
        case .absent: return nil
        case .year(let y): lo = Day(y, 1, 1)
        case .day(let d): lo = d
        }
        switch v.to {
        case .absent: return nil
        case .year(let y): hi = Day(y, 12, 31)
        case .day(let d): hi = d
        }
        return VisitWindow(lo, hi)
    }

    static func name(_ catalogue: [(id: Int, row: JSONValue)], _ id: Int) -> String {
        guard let row = catalogue.first(where: { $0.id == id })?.row else { return "region \(id)" }
        if case .object(let o) = row, let n = o["name"] {
            if case .string(let s) = n { return Py.text(s) }
            return Py.str(n)
        }
        return "region \(id)"
    }

    static func write(_ text: String, to path: String) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }

    /// `datetime.now().isoformat(timespec="seconds")`, on this device's clock.
    static func now() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.string(from: Date())
    }

    static func grouped(_ n: Int) -> String {
        let digits = String(n.magnitude)
        var out = ""
        for (i, c) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out.append(",") }
            out.append(c)
        }
        return (n < 0 ? "-" : "") + out
    }
}

/// A tile source that counts the tiles that did not arrive (`len(reader.failed)`).
final class FailureCounting: TileSource, @unchecked Sendable {
    private let base: any TileSource
    private let lock = NSLock()
    private var keys = Set<TileKey>()

    init(_ base: any TileSource) { self.base = base }

    var failed: Int { lock.withLock { keys.count } }

    func shapes(_ key: TileKey) async -> (shapes: [TileShape], failed: Bool) {
        let got = await base.shapes(key)
        if got.failed { lock.withLock { _ = keys.insert(key) } }
        return got
    }
}

/// `_resolve_coords` of `cli/reports.py`: coordinates to regions, through the cache that
/// `evidence` and `history` share. A point whose tile was not read comes back `tile_error`
/// and is not saved, so the next run asks again; with `noResolve` a point the cache does
/// not know is absent, and the callers count both as not read.
enum CoordResolution {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func resolve(_ coords: [CoordKey], catalogue: [(id: Int, row: JSONValue)], reads: CachedReads,
                        tiles: any TileSource, cachePath: String, zoom: Int, tolerance: Double, noResolve: Bool,
                        refresh: Bool, console: Console) async throws
        -> (known: [CoordKey: Resolution], catalogue: [(id: Int, row: JSONValue)])
    {
        var catalogue = catalogue
        let settings = JSONValue.object(JSONObject([("zoom", .int(zoom)), ("tolerance_deg", .double(tolerance))]))
        var known: [CoordKey: Resolution] = [:]
        if let data = FileManager.default.contents(atPath: cachePath) {
            let bytes = [UInt8](data)
            for r in (try? CoordMap.load(bytes)) ?? [] { known[CoordKey(lat: r.lat, lon: r.lon)] = r }
            let was = CoordMap.params(bytes)
            if !known.isEmpty, was != .object(JSONObject()), was != .null, !Py.eq(was, settings) {
                console.err("cache was built at \(Py.repr(was)) and you asked for \(Py.repr(settings)) — "
                    + "re-resolving everything rather than mixing two answers")
                known = [:]
            }
        }
        // A cache outlives catalogues: regions get split and renumbered.
        let ids = Set(catalogue.map(\.id))
        let valid = CoordMap.validOnly(Array(known.values), catalogue: ids)
        known = Dictionary(valid.map { (CoordKey(lat: $0.lat, lon: $0.lon), $0) }, uniquingKeysWith: { a, _ in a })
        if refresh { known = known.filter { $0.value.region != nil } }
        let todo = coords.filter { known[$0] == nil }
        if !todo.isEmpty && !noResolve {
            var resolver = RegionResolver(catalogue: ids, tiles: tiles, zoom: zoom, tolerance: tolerance)
            console.err("resolving \(EvidenceRun.grouped(todo.count)) coordinates against the live polygons "
                + "(tiles are cached; the first run is the slow one)...")
            let tick: @Sendable (Int, Int) -> Void = { i, total in
                if i % 200 == 0 || i == total {
                    console.err("  \(EvidenceRun.grouped(i))/\(EvidenceRun.grouped(total))")
                }
            }
            let points = todo.map { (lat: $0.lat, lon: $0.lon) }
            var found = try await resolver.resolveMany(points, onProgress: tick)
            let unknown = await resolver.unknownIDs
            if !unknown.subtracting(reads.cache.tileOnlyIDs()).isEmpty {
                if reads.cache.servedCatalogue {
                    // The cached catalogue predates the tiles: read it live, and ask again.
                    reads.cache.dropCatalogue()
                    catalogue = try await reads.regions()
                    try reads.cache.noteTileOnly(unknown.subtracting(Set(catalogue.map(\.id))))
                    resolver = RegionResolver(catalogue: Set(catalogue.map(\.id)), tiles: tiles, zoom: zoom,
                                              tolerance: tolerance)
                    found = try await resolver.resolveMany(points, onProgress: tick)
                } else {
                    console.err("the tiles carry \(unknown.count) region ids the live catalogue does not; points "
                        + "near them stay unresolved")
                    try reads.cache.noteTileOnly(unknown)
                }
            }
            for r in found { known[CoordKey(lat: r.lat, lon: r.lon)] = r }
            let saved = known.values.filter { !$0.unread }.sorted { ($0.lat, $0.lon) < ($1.lat, $1.lon) }
            do {
                let bytes = try CoordMap.encode(saved, params: settings)
                try FileManager.default.createDirectory(
                    atPath: URL(fileURLWithPath: cachePath).deletingLastPathComponent().path,
                    withIntermediateDirectories: true)
                try Data(bytes).write(to: URL(fileURLWithPath: cachePath))
            } catch {
                throw Failure(description: "\(cachePath): the coordinate cache cannot be written: \(error)")
            }
            console.err("cache: \(cachePath)")
        } else if !todo.isEmpty {
            console.err("\(EvidenceRun.grouped(todo.count)) coordinates are unresolved and --no-resolve is set")
        }
        return (known, catalogue)
    }
}

/// The readers of a Photos library this build has: on a Mac the Photos database
/// (`PhotosLibrarySource`); where there is no SQLite (Linux) none, and `evidence` says so
/// rather than reading nothing.
enum PhotoLibraries {
    static func open(_ path: String) -> (any PhotoSource)? { PhotosLibraries.reader(path) }
}

extension CLI {
    /// `evidence`: the reads with the cache (R7: one of the three commands that may have
    /// one), the tiles kept where Python keeps them, and the library's reader.
    static func runEvidence(_ e: Wanderfill.Evidence, _ reads: Reads, _ console: Console,
                            environment: [String: String], cwd: String) async throws(ReadError) -> Int32
    {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let workdir = home + "/.local/share/wanderfill"
        var days: [Day?] = []
        for (flag, text) in [("--since", e.since), ("--until", e.until)] {
            guard let text else { days.append(nil); continue }
            guard let day = try? Day.fromisoformat(JSONString(text)) else {
                console.err("error: \(flag): \(text) is not a date")
                return 2
            }
            days.append(day)
        }
        let library = e.library.map(Account.normalised) ?? home + "/Pictures/Photos Library.photoslibrary"
        guard let source = PhotoLibraries.open(library) else {
            console.err("error: reading a Photos library needs the Mac's reader, which this build does not have")
            return 2
        }
        let cache = ReadCache(root: workdir + "/cache", refresh: e.refresh)
        let tiles = TileReader(cacheDirectory: home + "/.cache/wanderfill/tiles")
        var o = EvidenceOptions(library: library, cache: e.cache.map(Account.normalised) ?? workdir + "/coords.json")
        o.out = e.out
        o.since = days[0]
        o.until = days[1]
        o.sinceText = e.since
        o.untilText = e.until
        o.exhibits = e.exhibits
        o.rules = EvidenceRules(shots: e.minShots, days: e.minDays, spreadKm: e.minSpreadKm, spots: e.minSpots,
                                singleDayHours: e.minHours, smallSpots: e.minSmallSpots)
        o.smallRegionKm = e.smallRegionKm
        o.zoom = e.zoom
        o.tolerance = e.tolerance
        o.documents = e.documents
        o.checkDates = e.checkDates
        o.copy = e.copy
        o.noResolve = e.noResolve
        o.refresh = e.refresh
        return try await EvidenceRun.run(o, reads: CachedReads(live: reads, cache: cache), source: source,
                                         tiles: tiles, console: console)
    }

}

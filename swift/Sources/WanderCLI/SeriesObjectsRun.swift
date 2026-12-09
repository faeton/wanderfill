import Foundation
import WanderGeo
import WanderModel
import WanderRead

/// `series-objects`: the file of every series object's place that the app bundles
/// (`SeriesObjects`), made and checked. Not a command of the Python package: it is for
/// whoever builds the app.
///
/// `harvest` reads the public tiles and needs no token. `check` reads `series/get-list`
/// with the token and compares each series' count with the file. Neither writes to the
/// profile, and neither can.
enum SeriesObjectsRun {
    // -- harvest --------------------------------------------------------------------------

    /// Status 0 and a file when every tile was read and the harvest agrees with itself.
    /// Otherwise 3, with what was not read, and no file: a file with a hole in it would be
    /// bundled as if it were the map.
    static func harvest(_ console: Console, out: String, guideZoom: Int, jobs: Int,
                        cache: String, wire: any TileWire = URLSessionTileWire(), made: String)
        async -> Int32
    {
        let path = Account.normalised(out)
        console.err("reading \(SeriesHarvest.layer) z\(guideZoom) whole "
                    + "(\(Account.grouped(1 << (2 * guideZoom))) tiles), then z9 where it shows "
                    + "objects, \(jobs) at a time; tiles are kept in \(Shown.oneLine(cache))")
        let reader = TileReader(cacheDirectory: cache, wire: wire)
        let speak = Throttle()
        let harvest: SeriesHarvest
        do {
            harvest = try await SeriesHarvest.run(
                reader: reader, guideZoom: guideZoom, jobs: jobs,
                progress: { label, done, total in
                    if speak.due(last: done == total) {
                        console.err("  \(label) \(Account.grouped(done))/\(Account.grouped(total))")
                    }
                })
        } catch {
            console.err("error: \(Shown.oneLine(error.message))")
            return 2
        }

        for level in [harvest.guide, harvest.fine] {
            console.out("\(SeriesHarvest.layer) z\(level.zoom): \(Account.grouped(level.read)) tiles read, "
                        + "\(Account.grouped(level.withObjects)) with objects, "
                        + "\(Account.grouped(level.failed.count)) failed")
        }
        console.out("\(Account.grouped(harvest.objects.count)) objects of "
                    + "\(Set(harvest.objects.map(\.seriesID)).count) series")
        if !harvest.failed.isEmpty {
            console.out("\nnot read (no answer, twice), and not the same as empty:")
            for key in harvest.failed.prefix(100) { console.out("  \(key)") }
            if harvest.failed.count > 100 {
                console.out("  … and \(Account.grouped(harvest.failed.count - 100)) more")
            }
        }
        if !harvest.notAtGuide.isEmpty {
            console.out("\n\(Account.grouped(harvest.notAtGuide.count)) objects are in a z9 tile "
                        + "and in no z\(guideZoom) tile (\(ids(harvest.notAtGuide))).")
            console.out("z\(guideZoom) does not show every object, so a z\(guideZoom) tile with "
                        + "none proves nothing. A finer --guide-zoom reads more tiles.")
        }
        if !harvest.notFound.isEmpty {
            console.out("\n\(Account.grouped(harvest.notFound.count)) objects were shown and are "
                        + "in no z9 tile where they belong (\(ids(harvest.notFound))).")
        }
        guard harvest.complete else {
            console.out("\nincomplete: nothing written. Run it again: tiles already read are "
                        + "not asked for twice.")
            return 3
        }
        console.out("every object z9 shows is shown at z\(guideZoom), and every one "
                    + "z\(guideZoom) shows was found at z9")

        let bytes: [UInt8]
        do {
            bytes = try SeriesObjects(made: made, zoom: harvest.fine.zoom,
                                      tilesRead: harvest.tilesRead, objects: harvest.objects).encoded()
        } catch {
            console.err("error: \(Shown.oneLine(error.message))")
            return 2
        }
        do {
            let parent = (path as NSString).deletingLastPathComponent
            if !parent.isEmpty {
                try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
            }
            try Data(bytes).write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            console.err("error: \(Shown.oneLine(path)) cannot be written")
            return 2
        }
        console.out("wrote \(path) (\(Account.grouped(bytes.count)) bytes), made \(made)")
        return 0
    }

    /// Today in UTC, as the file's date is written.
    static func today(_ now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let d = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    /// A harvest's own tiles, by day: a second run that day reads only what failed, and
    /// another day's harvest starts from nothing.
    static func cacheDirectory(made: String) -> String {
        NSHomeDirectory() + "/.cache/wanderfill/series-harvest/\(made)"
    }

    private static func ids(_ all: [Int]) -> String {
        all.prefix(12).map(String.init).joined(separator: ", ") + (all.count > 12 ? ", …" : "")
    }

    // -- check ----------------------------------------------------------------------------

    /// Each series' count in the file beside `count` of `series/get-list`. Status 0 when
    /// every series agrees, 1 when one does not.
    ///
    /// A count is not the whole of it: the map draws some objects the lists do not count
    /// (a World Heritage Site of several countries is one object in each), and a list can
    /// hold an object the map has no place for. With `ids`, every series' own list is read
    /// too, and the ids that are in the file or in the list and not in both are printed.
    static func check(_ reads: Reads, _ console: Console, file: String, ids: Bool = false)
        async throws(ReadError) -> Int32
    {
        // The file first: one that cannot be read costs no request.
        let path = Account.normalised(file)
        let objects = try load(path)
        let answer = try await reads.seriesList()
        let status = try compare(objects, path: path, with: answer, console)
        guard ids else { return status }

        let series = Set(try rows(answer).map(\.id)).union(objects.counts.keys).sorted()
        console.err("reading the lists of \(series.count) series...")
        var lists: [(series: Int, items: Set<Int>?, problem: String)] = []
        for (n, id) in series.enumerated() {
            do throws(ReadError) {
                lists.append((id, try items(try await reads.series(id)), ""))
            } catch {
                lists.append((id, nil, error.message))
            }
            reads.progress?("series lists", n + 1, series.count)
        }
        return max(status, compareIDs(objects, lists: lists, console))
    }

    /// The ids of one series' own list, `items2` of the legacy surface.
    static func items(_ raw: JSONValue) throws(ReadError) -> Set<Int> {
        guard case .object(let answer) = raw, case .array(let rows)? = answer["items2"] else {
            throw Account.malformed("V2/: the answer has no 'items2' list")
        }
        var out = Set<Int>()
        for row in rows {
            guard case .object(let r) = row else { throw Account.malformed("V2/: an item that is not an object") }
            switch r["id"] {
            case .int(let n)?: out.insert(n)
            case .string(let s)?:
                guard let n = Int(Py.text(s)) else { fallthrough }
                out.insert(n)
            default: throw Account.malformed("V2/: an item without an id that is a number")
            }
        }
        return out
    }

    /// For each series, the ids in the file and not in its list, and in its list and not
    /// in the file. Ids only: an object's name is not this command's to print. Status 0
    /// when every series was read and has the same ids in both.
    static func compareIDs(_ objects: SeriesObjects,
                           lists: [(series: Int, items: Set<Int>?, problem: String)],
                           _ console: Console) -> Int32
    {
        var mine: [Int: Set<Int>] = [:]
        for o in objects.objects { mine[o.seriesID, default: []].insert(o.id) }
        console.out("\nids, the file beside each series' own list:")
        var same = 0, wrong = 0
        for (series, items, problem) in lists {
            guard let items else {
                console.out("series \(series): its list could not be read: \(Shown.oneLine(problem))")
                wrong += 1
                continue
            }
            let file = mine[series] ?? []
            let onlyFile = file.subtracting(items).sorted(), onlyList = items.subtracting(file).sorted()
            if onlyFile.isEmpty && onlyList.isEmpty {
                same += 1
                continue
            }
            wrong += 1
            for (ids, place) in [(onlyFile, "in the file only"), (onlyList, "in the list only")]
                where !ids.isEmpty {
                console.out("series \(series): \(Account.grouped(ids.count)) \(place): "
                            + ids.map(String.init).joined(separator: ", "))
            }
        }
        console.out("\(same) of \(lists.count) series have the same ids in the file and in their list.")
        return wrong == 0 ? 0 : 1
    }

    static func load(_ path: String) throws(ReadError) -> SeriesObjects {
        guard let data = FileManager.default.contents(atPath: path) else {
            throw ReadError(.local, "\(Shown.oneLine(path)) cannot be read")
        }
        do {
            return try SeriesObjects(decoding: [UInt8](data))
        } catch {
            throw ReadError(.local, "\(Shown.oneLine(path)): \(error.message)")
        }
    }

    /// The table, a row for every series of the answer and of the file. The difference is
    /// the file's count less the answer's.
    static func compare(_ objects: SeriesObjects, path: String, with answer: JSONValue,
                        _ console: Console) throws(ReadError) -> Int32
    {
        let listed = try rows(answer)
        let mine = objects.counts

        console.out("\(path): made \(objects.made) from z\(objects.zoom), "
                    + "\(Account.grouped(objects.tilesRead)) tiles read")
        console.out("series   file  get-list  difference  name")
        var differ = 0
        func line(_ id: Int, _ file: Int, _ list: Int?, _ name: String) {
            let difference = file - (list ?? 0)
            if difference != 0 { differ += 1 }
            console.out(Account.pad(String(id), 6) + Account.pad(String(file), 7)
                        + Account.pad(list.map(String.init) ?? "-", 10)
                        + Account.pad(difference > 0 ? "+\(difference)" : String(difference), 12)
                        + "  " + Shown.oneLine(name))
        }
        for row in listed.sorted(by: { $0.id < $1.id }) {
            line(row.id, mine[row.id] ?? 0, row.count, row.name)
        }
        let known = Set(listed.map(\.id))
        for id in mine.keys.sorted() where !known.contains(id) {
            line(id, mine[id] ?? 0, nil, "(not in get-list)")
        }
        let total = listed.reduce(0) { $0 + $1.count }
        console.out("\n\(listed.count) series in get-list, \(mine.count) in the file: "
                    + (differ == 0 ? "every count is equal" : "\(differ) differ") + ". "
                    + "\(Account.grouped(objects.objects.count)) objects in the file, "
                    + "\(Account.grouped(total)) in get-list.")
        return differ == 0 ? 0 : 1
    }

    /// The rows of `series/get-list` (keys in docs/nomadmania-api.md). An answer without
    /// its list, or a row without its id or count, is an error and not a series of none.
    static func rows(_ raw: JSONValue) throws(ReadError) -> [(id: Int, count: Int, name: String)] {
        guard case .object(let answer) = raw, case .array(let data)? = answer["data"] else {
            throw Account.malformed("series/get-list: the answer has no 'data' list")
        }
        var out: [(id: Int, count: Int, name: String)] = []
        for row in data {
            guard case .object(let r) = row, case .int(let id)? = r["id"],
                  case .int(let count)? = r["count"]
            else { throw Account.malformed("series/get-list: a row without a whole 'id' and 'count'") }
            var name = ""
            if case .string(let s)? = r["name"] { name = Py.text(s) }
            out.append((id, count, name))
        }
        guard !out.isEmpty else { throw Account.malformed("series/get-list: no series at all") }
        return out
    }
}

/// Lets a line through every two seconds, and the last one always.
final class Throttle: @unchecked Sendable {
    private let lock = NSLock()
    private var last: ContinuousClock.Instant?

    func due(last isLast: Bool) -> Bool {
        let now = ContinuousClock.now
        return lock.withLock {
            if !isLast, let last, now - last < .seconds(2) { return false }
            last = now
            return true
        }
    }
}

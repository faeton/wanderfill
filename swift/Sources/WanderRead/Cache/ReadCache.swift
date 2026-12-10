import Foundation
import WanderModel

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// A saved time: the moment, and the offset it was written with.
struct Stamp: Equatable {
    /// Microseconds since 1970 UTC.
    let micros: Int
    let offsetSeconds: Int

    /// `datetime.fromisoformat` for what `isoformat()` of an aware time writes:
    /// `2026-01-01T00:00:00[.ffffff]+00:00`, or `Z`. A time with no offset is `nil`, as
    /// the cache refuses a naive timestamp; so is any other spelling, which makes that
    /// file a miss and not a crash.
    static func parse(_ text: String) -> Stamp? {
        let b = Array(text.utf8)
        guard b.count >= 20 else { return nil }
        func num(_ from: Int, _ n: Int) -> Int? {
            guard from + n <= b.count else { return nil }
            var v = 0
            for c in b[from..<(from + n)] {
                guard (0x30...0x39).contains(c) else { return nil }
                v = v * 10 + Int(c - 0x30)
            }
            return v
        }
        guard let y = num(0, 4), b[4] == 0x2D, let mo = num(5, 2), b[7] == 0x2D,
              let d = num(8, 2), b[10] == 0x54 || b[10] == 0x20, let h = num(11, 2),
              b[13] == 0x3A, let mi = num(14, 2), b[16] == 0x3A, let s = num(17, 2),
              (1...9999).contains(y), (1...12).contains(mo), d >= 1,
              d <= Day.monthLength(y, mo), h < 24, mi < 60, s < 60
        else { return nil }
        var i = 19
        var micro = 0
        if i < b.count, b[i] == 0x2E {
            i += 1
            var digits = 0
            while i < b.count, (0x30...0x39).contains(b[i]), digits < 6 {
                micro = micro * 10 + Int(b[i] - 0x30)
                digits += 1
                i += 1
            }
            guard digits == 3 || digits == 6 else { return nil }
            if digits == 3 { micro *= 1000 }
        }
        var offset = 0
        if i == b.count - 1, b[i] == 0x5A {
            offset = 0
        } else {
            guard i + 6 == b.count, b[i] == 0x2B || b[i] == 0x2D, let oh = num(i + 1, 2),
                  b[i + 3] == 0x3A, let om = num(i + 4, 2), oh < 24, om < 60
            else { return nil }
            offset = (oh * 3600 + om * 60) * (b[i] == 0x2D ? -1 : 1)
        }
        let days = Day(y, mo, d).daysSinceEpoch
        return Stamp(micros: ((days * 86400 + h * 3600 + mi * 60 + s) - offset) * 1_000_000 + micro,
                     offsetSeconds: offset)
    }

    /// `isoformat()`, with the offset it was read with.
    var iso: String {
        let local = micros + offsetSeconds * 1_000_000
        let seconds = local >= 0 ? local / 1_000_000 : (local - 999_999) / 1_000_000
        let micro = local - seconds * 1_000_000
        let days = seconds >= 0 ? seconds / 86400 : (seconds - 86399) / 86400
        let rem = seconds - days * 86400
        func p(_ n: Int, _ w: Int) -> String {
            let s = String(n)
            return String(repeating: "0", count: max(0, w - s.count)) + s
        }
        let d = Day.fromDaysSinceEpoch(days)
        var out = "\(d)T\(p(rem / 3600, 2)):\(p(rem % 3600 / 60, 2)):\(p(rem % 60, 2))"
        if micro != 0 { out += ".\(p(micro, 6))" }
        let o = abs(offsetSeconds)
        return out + (offsetSeconds < 0 ? "-" : "+") + "\(p(o / 3600, 2)):\(p(o % 3600 / 60, 2))"
    }
}

/// A disk cache for the commands that only read and only report, so a slow link is not
/// paid twice (`api/cache.py`).
///
/// - the catalogue, 173 KB plain, kept 30 days. A stale id is caught downstream;
/// - every visit of a region, per account: reused only while the region's live summary
///   (visit count, first and last year, best quality) still matches the one it was saved
///   under, and for 7 days at most. That does **not** catch a date moved inside the same
///   year, which is why a report says the cache's age and a form is answered live.
///
/// **What it never holds is anything a write is planned or checked against.** That is why
/// this is its own type and `Reads` has no cache: plan, apply, check, export and the undo
/// commands take `Reads`, and cannot be handed this (docs/swift-rebuild.md, section 4.2).
///
/// The files are a dated record of where somebody was: mode 0600, in the owner's work
/// directory. Swift's cache is its own; it never reads Python's (section 6.1).
package final class ReadCache: @unchecked Sendable {
    package static let catalogueMaxAge = 30 * 86400
    package static let visitsMaxAge = 7 * 86400
    /// The fields of a region's summary that move when its visits do.
    static let summaryFields = ["no_of_visits", "first_visited_in_year", "last_visited_in_year",
                                "best_visit_quality"]

    package let root: String
    /// `--refresh`: reads nothing, writes everything.
    package let refresh: Bool
    private let nowISO: @Sendable () -> String
    private let lock = NSLock()
    private var _notes: [String] = []
    private var _servedCatalogue = false

    package init(root: String, refresh: Bool = false,
                 nowISO: @escaping @Sendable () -> String = PythonClock.utcNowISO) {
        self.root = root
        self.refresh = refresh
        self.nowISO = nowISO
    }

    /// One line for each decision, for the command to print.
    package var notes: [String] { lock.withLock { _notes } }
    package var servedCatalogue: Bool { lock.withLock { _servedCatalogue } }

    func note(_ line: String) { lock.withLock { _notes.append(line) } }

    private func now() -> Stamp { Stamp.parse(nowISO()) ?? Stamp(micros: 0, offsetSeconds: 0) }

    // -- files ----------------------------------------------------------------------------

    private func path(_ name: String) -> String { root + "/" + name }

    /// What `use` makes of a file, or of `nil` when it is not there or not JSON. A file can
    /// nest a value deeper than a thread's stack can let go of: the file is read, used and
    /// let go of on `DeepStack`, and only what `use` keeps comes back.
    func load<T: Sendable>(_ name: String, _ use: @escaping @Sendable (JSONValue?) -> T) -> T {
        let file = path(name)
        return DeepStack.run { () in
            guard let data = FileManager.default.contents(atPath: file) else { return use(nil) }
            return use(try? JSONParser.parse([UInt8](data)))
        }
    }

    /// Whole or not at all, and private from the moment it exists: a new file of mode
    /// 0600 beside it, renamed over it.
    func save(_ name: String, _ payload: JSONValue) throws(ReadError) {
        let failed = ReadError(.local, "the cache file \(name) cannot be written")
        do {
            try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        } catch { throw failed }
        // The writer calls itself for each level of a value: a deep one is written on
        // `DeepStack`.
        guard let bytes = DeepStack.run({ () in
            try? JSONWriter.encode(payload, JSONDialect(separators: (",", ":")))
        }) else { throw failed }
        let tmp = path(".\(name).\(UInt64.random(in: 0...UInt64.max))")
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw failed }
        var ok = bytes.withUnsafeBytes { buf in
            var done = 0
            while done < buf.count {
                let n = write(fd, buf.baseAddress! + done, buf.count - done)
                if n <= 0 { return false }
                done += n
            }
            return true
        }
        ok = close(fd) == 0 && ok
        if ok { ok = rename(tmp, path(name)) == 0 }
        if !ok {
            unlink(tmp)
            throw failed
        }
    }

    // -- the catalogue --------------------------------------------------------------------

    /// The saved catalogue's `data`, if there is one and it is under 30 days old.
    func catalogue() -> JSONObject? {
        if refresh { return nil }
        // A damaged file is a miss, not a crash.
        let found = load("catalogue.json") { file -> (data: JSONObject, saved: Stamp)? in
            guard case .object(let got)? = file,
                  case .string(let savedText)? = got["saved"], let text = savedText.string,
                  let saved = Stamp.parse(text),
                  case .object(let data)? = got["data"], data.count > 0
            else { return nil }
            return (data, saved)
        }
        guard let (data, saved) = found else { return nil }
        let now = now()
        if now.micros - saved.micros > Self.catalogueMaxAge * 1_000_000 { return nil }
        lock.withLock {
            _servedCatalogue = true
            _notes.append("region catalogue from cache (\(Self.ageWords(saved, now)); "
                          + "--refresh re-reads)")
        }
        return data
    }

    func putCatalogue(_ data: JSONValue) throws(ReadError) {
        try save("catalogue.json", .object(JSONObject([
            ("saved", .string(JSONString(now().iso))), ("data", data),
        ])))
    }

    /// Forget the catalogue: the live tiles have shown it is out of date.
    package func dropCatalogue() {
        unlink(path("catalogue.json"))
        lock.withLock {
            _servedCatalogue = false
            _notes.append("region catalogue was stale (the tiles carry newer regions); re-read")
        }
    }

    /// Region ids seen in tiles that a live catalogue also lacked, remembered so that they
    /// do not mark every later cached catalogue as stale.
    package func tileOnlyIDs() -> Set<Int> {
        load("tile-only.json") { file in
            guard case .object(let got)? = file, case .array(let ids)? = got["ids"] else { return [] }
            var out = Set<Int>()
            for v in ids {
                guard let n = PyInt.int(v) else { return [] }
                out.insert(n)
            }
            return out
        }
    }

    package func noteTileOnly(_ ids: Set<Int>) throws(ReadError) {
        if ids.isEmpty { return }
        let all = tileOnlyIDs().union(ids).sorted()
        try save("tile-only.json", .object(JSONObject([("ids", .array(all.map(JSONValue.int)))])))
    }

    // -- visit records --------------------------------------------------------------------

    /// `summary_of`: a region's visit fingerprint, or `nil` when the row cannot vouch for
    /// anything.
    static func summary(of row: JSONValue?) -> [JSONValue]? {
        guard case .object(let r)? = row, r.count > 0 else { return nil }
        var out: [JSONValue] = []
        for f in summaryFields {
            guard let v = r[f] else { return nil }
            out.append(v)
        }
        return out
    }

    private struct Entry {
        let summary: JSONValue
        let saved: Stamp
        let rows: [JSONValue]
    }

    /// The account's file, keeping only the entries whose every field parses.
    private func entries(_ account: Int) -> [(region: Int, entry: Entry)] {
        load("visits-\(account).json") { file in
            guard case .object(let got)? = file else { return [] }
            var out: [(region: Int, entry: Entry)] = []
            var at: [Int: Int] = [:]
            for e in got.entries {
                // A damaged entry: the region is read live.
                guard case .object(let entry) = e.value, case .array(let rows)? = entry["rows"],
                      rows.allSatisfy({ if case .object = $0 { return true } else { return false } }),
                      let key = e.key.string, let region = PyInt.parse(key),
                      let summary = entry["summary"],
                      case .string(let savedText)? = entry["saved"], let text = savedText.string,
                      let saved = Stamp.parse(text)
                else { continue }
                let made = Entry(summary: summary, saved: saved, rows: rows)
                if let i = at[region] {
                    out[i].entry = made
                } else {
                    at[region] = out.count
                    out.append((region, made))
                }
            }
            return out
        }
    }

    /// The saved rows of every region whose summary still matches. The others are absent.
    func visits(_ account: Int, _ summaries: [Int: [JSONValue]?]) -> [Int: [JSONValue]] {
        if refresh { return [:] }
        let now = now()
        var out: [Int: [JSONValue]] = [:]
        for (region, entry) in entries(account) {
            guard let want = summaries[region] ?? nil, Py.eq(entry.summary, .array(want)) else {
                continue
            }
            if now.micros - entry.saved.micros > Self.visitsMaxAge * 1_000_000 { continue }
            out[region] = entry.rows
        }
        return out
    }

    /// Merge freshly read regions into the account's file. One with no summary is skipped.
    func putVisits(_ account: Int, _ rows: [(region: Int, rows: [JSONValue])],
                   _ summaries: [Int: [JSONValue]?]) throws(ReadError)
    {
        func made(_ summary: JSONValue, _ saved: String, _ rows: [JSONValue]) -> JSONValue {
            .object(JSONObject([("summary", summary), ("saved", .string(JSONString(saved))),
                                ("rows", .array(rows))]))
        }
        // Rebuilt from the entries that parse, so a damaged one is dropped.
        var got = JSONObject()
        for (region, e) in entries(account) {
            got[String(region)] = made(e.summary, e.saved.iso, e.rows)
        }
        let stamp = now().iso
        for (region, raw) in rows {
            if let summary = summaries[region] ?? nil {
                got[String(region)] = made(.array(summary), stamp, raw)
            }
        }
        try save("visits-\(account).json", .object(got))
    }

    /// `age_words`
    static func ageWords(_ saved: Stamp, _ now: Stamp) -> String {
        let s = Double(now.micros - saved.micros) / 1e6
        if s < 3600 { return "\(Int((s / 60).rounded(.down))) min old" }
        if s < 2 * 86400 { return "\(Int((s / 3600).rounded(.down))) h old" }
        return "\(Int((s / 86400).rounded(.down))) days old"
    }
}

/// The reads that may be answered from the cache: the catalogue and the visit records.
/// Everything else goes to `live`.
///
/// **Only `history`, `evidence` and `share` make one** (R7). A function that plans,
/// applies, checks or exports takes `Reads`, and this is not a `Reads`.
package struct CachedReads: Sendable {
    package let live: Reads
    package let cache: ReadCache

    package init(live: Reads, cache: ReadCache) {
        self.live = live
        self.cache = cache
    }

    /// The catalogue, from the cache while it is fresh, else read and saved.
    package func regions() async throws(ReadError) -> [(id: Int, row: JSONValue)] {
        let action = ReadEndpoint.regionsList.action
        if let data = cache.catalogue() { return try Reads.catalogue(.object(data), action) }
        guard case .object(let o) = try await live.t.send(.regionsList), let data = o["data"] else {
            throw .malformed(action, "the answer has no 'data'")
        }
        try cache.putCatalogue(data)
        return try Reads.catalogue(data, action)
    }

    /// Every visit of many regions: from the cache where its summary still vouches, else
    /// live (`visits_for_regions`). `summaries` is a `regionYears()` result, by region.
    /// Without it, or without the account, everything is read live and nothing is saved.
    package func visitsForRegions(_ regions: [Int], summaries: [Int: JSONValue]? = nil,
                                  account: Int? = nil)
        async throws(ReadError) -> [(region: Int, visits: [Visit])]
    {
        let wanted = Array(Set(regions)).sorted()
        var sigs: [Int: [JSONValue]?] = [:]
        for r in wanted { sigs[r] = .some(ReadCache.summary(of: summaries?[r])) }
        var cached: [Int: [JSONValue]] = [:]
        if summaries != nil, let account { cached = cache.visits(account, sigs) }
        let todo = wanted.filter { cached[$0] == nil }
        let fresh = Array(zip(todo, try await live.visitRows(todo)))
        if let summaries, let account, !fresh.isEmpty {
            // Never keep an answer the summary contradicts: it says there are visits and
            // the list came back empty. Use it this once, and ask again next time.
            let keep = fresh.filter { region, rows in
                if !rows.isEmpty { return true }
                guard case .object(let s)? = summaries[region], let n = s["no_of_visits"] else {
                    return true
                }
                return !Py.truthy(n)
            }
            try cache.putVisits(account, keep.map { (region: $0.0, rows: $0.1) }, sigs)
        }
        if !cached.isEmpty {
            cache.note("visit records: \(cached.count) of \(wanted.count) regions from cache, "
                       + "\(fresh.count) read live")
        }
        let action = ReadEndpoint.visitsToRegion(0).action
        var raw = cached
        for (region, rows) in fresh { raw[region] = rows }
        var out: [(region: Int, visits: [Visit])] = []
        for region in wanted {
            var visits: [Visit] = []
            for row in raw[region] ?? [] {
                visits.append(try Parse.visit(row, region: region, action: action))
            }
            out.append((region, visits))
        }
        return out
    }
}

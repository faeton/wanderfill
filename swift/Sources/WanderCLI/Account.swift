import Foundation
import WanderModel
import WanderRead

/// The account as the server has it: `whoami`, `export` and `state` (`cli/account.py`).
///
/// All three only read the profile. `export` writes one local file, the dump. None of them
/// is given a cache: an export is what to compare with if anything later looks wrong, and
/// it is read live.
enum Account {
    /// What a command cannot do with an answer of another shape. Python falls over these
    /// with a traceback; here it is an error like any other, in exit status 2.
    static func malformed(_ what: String) -> ReadError {
        ReadError(.malformed, what)
    }

    // -- whoami ---------------------------------------------------------------------------

    /// Which account does this token belong to?
    ///
    /// Answered with `status-quick` and not `status`, which has no account id at all. The
    /// id is the whole question: "the token works" is not "the token is the account you
    /// think it is".
    static func whoami(_ reads: Reads, _ console: Console) async throws(ReadError) -> Int32 {
        let status = try await reads.statusQuick()
        console.out(String(String.UnicodeScalarView(Array(dumps(status).unicodeScalars.prefix(2000)))))
        return 0
    }

    // -- export ---------------------------------------------------------------------------

    static func export(_ reads: Reads, _ console: Console, out: String?, full: Bool)
        async throws(ReadError) -> Int32
    {
        console.err("reading catalogue and profile state...")
        let regions = try await reads.regions()
        let visited = try sorted(try await reads.visitedRegionIDsLoose(), "visited regions")
        var data = JSONObject()
        data["account"] = .int(try await reads.accountID())
        data["regions_in_catalogue"] = .int(regions.count)
        data["visited_regions"] = .array(visited)
        data["visited_dare"] = .array(try sorted(try await reads.visitedDareIDsLoose(), "DARE areas"))
        data["countries"] = .array(try await reads.countries())
        if full {
            console.err("reading visits for \(visited.count) regions...")
            var ids: [Int] = []
            for v in visited {
                guard case .int(let id) = v else { throw malformed("a visited region is not a number") }
                ids.append(id)
            }
            // Live: an export is the rollback reference, and never comes from a cache.
            var visits = JSONObject()
            for (region, rows) in try await reads.visitsForRegions(ids) {
                visits[String(region)] = .array(rows.map { v in
                    .object(JSONObject([
                        ("id", .int(v.id.raw)),
                        ("from", v.from.iso.map { .string(JSONString($0)) } ?? .null),
                        ("to", v.to.iso.map { .string(JSONString($0)) } ?? .null),
                        ("quality", .int(v.quality.raw)),
                        ("trip_id", v.trip.map { .int($0.raw) } ?? .null),
                    ]))
                })
            }
            data["visits"] = .object(visits)
        }
        let text = dumps(.object(data))
        guard let out else {
            console.out(text)
            return 0
        }
        // `workspace/` is gitignored, so a fresh clone does not have it: without this the
        // first export would fail after all its reads, on the step that matters.
        let path = normalised(out)
        let parent = (path as NSString).deletingLastPathComponent
        do {
            if !parent.isEmpty {
                try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
            }
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        } catch {
            throw ReadError(.local, "\(Shown.oneLine(path)) cannot be written")
        }
        console.out("wrote \(path) (\(grouped(text.unicodeScalars.count)) bytes)")
        return 0
    }

    // -- state ----------------------------------------------------------------------------

    /// A read-only view of the hand-ticked lists, which nothing derives for you: nothing
    /// fills KYE or a series in from your visits, so an unread list looks identical to a
    /// list you have nothing for.
    static func state(_ reads: Reads, _ console: Console, series: Int?) async throws(ReadError) -> Int32 {
        guard case .object(let kye) = try await reads.kye() else {
            throw malformed("kye/get-kye: the answer is not an object")
        }
        let ticked: Int
        switch kye["visited"] {
        case nil: ticked = 0
        case .array(let a)?: ticked = a.count
        case .object(let o)?: ticked = o.count
        case .string(let s)?: ticked = s.codePointArray.count
        default: throw malformed("kye/get-kye: 'visited' is not a list")
        }
        let total = kye["max"] ?? .int(0)
        if Py.truthy(total) {
            guard case .int(let n) = total else { throw malformed("kye/get-kye: 'max' is not a number") }
            let percent = String(format: "%.0f", 100.0 * Double(ticked) / Double(n))
            console.out("KYE           \(pad(String(ticked), 4)) / \(n)   (\(percent)%)")
        } else {
            console.out("KYE           unavailable")
        }

        // Only the TCC destinations no region covers; the rest of the 330 follow from
        // regions and are not listed by any endpoint.
        do throws(ReadError) {
            let tcc = try await reads.tcc()
            var hand: [JSONString] = []
            for (_, row) in tcc where Py.eq(row["visited"] ?? .null, .int(1)) {
                guard case .string(let name)? = row["name"] else {
                    throw malformed("quickEnter/get-regions: a TCC row has no name in text")
                }
                hand.append(name)
            }
            hand.sort(by: JSONString.pythonLess)
            console.out("TCC by hand   \(pad(String(hand.count), 4)) / \(tcc.count)   "
                        + "(the rest of TCC follows from regions)")
            for name in hand { console.out("                \(Py.text(name))") }
        } catch where error.kind == .unproven {
            console.out("TCC by hand   unavailable")
        }

        if let series, series != 0 {
            guard case .object(let s) = try await reads.series(series) else {
                throw malformed("V2/: the answer is not an object")
            }
            let score: String
            switch s["score"] {
            case .int(let n)?: score = pad(String(n), 4)
            case .string(let t)?: score = pad(Py.text(t), 4)
            default: throw malformed("V2/: series \(series) has no score")
            }
            console.out("series \(pad(String(series), 6, left: true)) \(score) / "
                        + "\(Py.str(s["max"] ?? .null))   \(Py.str(s["title"] ?? .null))")
        } else {
            console.out("series: pass --series <id> for one list (1 = World Capitals, 22 = WHS).")
        }

        console.out("\ncountries, by the server's stored YES and by recomputing the rule:")
        var stored: [(id: JSONValue, row: JSONObject)] = []
        for row in try await reads.countries() {
            guard case .object(let r) = row, let id = r["country_id"] else {
                throw malformed("slow/get-slow-app: a country has no 'country_id'")
            }
            if let i = stored.firstIndex(where: { Py.eq($0.id, id) }) {
                stored[i].row = r
            } else {
                stored.append((id, r))
            }
        }
        let mine = try await reads.yesScores()
        console.out("  stored (this is the ranking) \(try sum(stored.map { $0.row["yes_stored"] ?? .int(0) }))")
        console.out("  recomputed here              \(mine.reduce(0) { $0 + $1.yes })")
        func storedYes(_ id: JSONValue) -> JSONValue {
            stored.first { Py.eq($0.id, id) }?.row["yes_stored"] ?? .null
        }
        let disagree = try names(mine.filter { !Py.eq(storedYes($0.countryID), .int($0.yes)) })
        if !disagree.isEmpty {
            console.out("  \(disagree.count) disagree: \(disagree.prefix(12).joined(separator: ", "))"
                        + (disagree.count > 12 ? " …" : ""))
            console.out("  The stored field lags a batch job. Where they differ it is usually right.")
        }
        let undated = try names(mine.filter(\.undated))
        if !undated.isEmpty {
            console.out("\n  marked visited but carrying no year "
                        + "(\(undated.count)): \(undated.joined(separator: ", "))")
            console.out("  Each costs 8. Dating one only gains if the real year is recent —")
            console.out("  use yes_delta() rather than assuming.")
        }
        return 0
    }

    // -- as Python writes it --------------------------------------------------------------

    /// `json.dumps(value, indent=1, ensure_ascii=False)`
    static func dumps(_ value: JSONValue) -> String {
        let bytes = (try? JSONWriter.encode(value, JSONDialect(indent: 1, ensureASCII: false)))
            ?? (try? JSONWriter.encode(value, JSONDialect(indent: 1))) ?? []
        return String(decoding: bytes, as: UTF8.self)
    }

    /// `sorted(values)`, or an error where Python cannot order them.
    static func sorted(_ values: [JSONValue], _ what: String) throws(ReadError) -> [JSONValue] {
        do {
            return try PySort.sorted(values, by: Py.lt)
        } catch {
            throw malformed("the \(what) cannot be put in order: \(error.message)")
        }
    }

    /// The countries' names, sorted as Python sorts text.
    static func names(_ scores: [YesScore]) throws(ReadError) -> [String] {
        var out: [JSONString] = []
        for s in scores {
            guard case .string(let name) = s.country else {
                throw malformed("slow/get-slow-app: a country's name is not text")
            }
            out.append(name)
        }
        return out.sorted(by: JSONString.pythonLess).map(Py.text)
    }

    /// `sum(...)` of whole numbers, as text; of anything else, an error.
    static func sum(_ values: [JSONValue]) throws(ReadError) -> String {
        var total = 0
        var fraction: Double?
        for v in values {
            switch v {
            case .int(let n): total += n
            case .bool(let b): total += b ? 1 : 0
            case .double(let d): fraction = (fraction ?? 0) + d
            default: throw malformed("slow/get-slow-app: a stored YES is not a number")
            }
        }
        if let fraction { return PythonFloat.repr(Double(total) + fraction) }
        return String(total)
    }

    /// `f"{text:>width}"`, or `<` with `left`.
    static func pad(_ text: String, _ width: Int, left: Bool = false) -> String {
        let fill = String(repeating: " ", count: max(0, width - text.unicodeScalars.count))
        return left ? text + fill : fill + text
    }

    /// `f"{n:,}"`
    static func grouped(_ n: Int) -> String {
        let digits = Array(String(n))
        var out = ""
        for (i, d) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out += "," }
            out.append(d)
        }
        return out
    }

    /// `str(Path(text))`: no doubled slash, no `.` step, no slash at the end.
    static func normalised(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }
        let joined = parts.joined(separator: "/")
        if path.hasPrefix("/") { return "/" + joined }
        return joined.isEmpty ? "." : joined
    }
}

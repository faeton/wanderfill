import WanderModel

// The list half of `plan/review.py`, from `FORMAT = 1` to the replies: one list of
// questions with everything the owner was told beside it (`Manifest`), the one form in
// which it is hashed, saved, loaded and shown, its page, and the answers that come back.

/// `review.Manifest`: one list of questions, with everything the owner was told beside it.
///
/// `sha256` is what an answer is bound to: the canonical JSON of everything but `created`.
/// Every value is checked and put into one form: ids as text where they are keys, times as
/// ISO text with no zone, sets sorted, coordinates to 5 decimals and distances to 3, so that
/// no hash hangs on the last bit of a float. What does not fit is `PlanInvalid`, in
/// Python's words.
public struct SeriesList: Sendable {
    public static let format = 1
    public static let answersFormat = 1
    public static let maxAnswersBytes = 5_000_000

    static let paramFields = ["since", "until", "radius_km", "origins", "skip", "speeds"]
    static let speedFields = ["fast_kmh", "min_leg_km", "impossible_kmh", "impossible_km",
                              "burst_minutes"]
    static let recallFields = ["ticked", "located", "found", "no_photo"]
    /// `_LEFT_OUT` and `_AGAINST`
    static let leftOutFields = ["fast", "conflict", "span_none", "span_airports", "after_until",
                                "no_utc"]
    static let candidateFields = ["series", "item", "series_name", "name", "lat", "lon", "km",
                                  "at", "photos", "days", "origins", "fast_near", "conflict",
                                  "thin", "one_spot"]
    static let storedFields = ["sha256", "created", "format", "account", "params", "coverage",
                               "left_out", "candidates"]
    /// `ORIGINS` of `sources/photos_app.py`, sorted, as a message lists them. Not
    /// `Origin.allCases`: `added-when-taken` is PhotoKit's, and no list of Python's has it.
    static let origins = ["airdrop", "glasses", "other", "own-camera", "unknown"]

    public let account: Int
    public let created: String
    /// `since`, `until`, `radius_km`, `origins`, `skip` and `speeds`, in that order.
    public let params: JSONObject
    /// `tiles_read`, `tiles_unread`, `recall` by series id, and `skipped` where there is one.
    public let coverage: JSONObject
    public let leftOut: JSONObject
    public let candidates: [SeriesCandidate]

    // -- the one form -------------------------------------------------------------------

    /// `_content()`: what is hashed.
    public var content: JSONObject {
        JSONObject([("format", .int(Self.format)), ("account", .int(account)),
                    ("params", .object(params)), ("coverage", .object(coverage)),
                    ("left_out", .object(leftOut)), ("candidates", .array(candidates.map(Self.row)))])
    }

    /// `sha256`: the hash of the content's canonical JSON. Every text in it was mended
    /// and every number is finite, so it always has one.
    public var sha256: String { try! Manifest.sha256Of(.object(content)) }

    /// `_stored()`: the file, and the page's data.
    public var stored: JSONObject {
        var out = JSONObject([("sha256", jsonString(sha256)), ("created", jsonString(created))])
        for e in content.entries { out[e.key] = e.value }
        return out
    }

    /// `to_json()`: the bytes of the file.
    public func json() -> [UInt8] { try! JSONWriter.encode(.object(stored), .list) }

    /// `_row_of`: a candidate as JSON has it.
    public static func row(_ c: SeriesCandidate) -> JSONValue {
        .object(JSONObject([
            ("series", .int(c.series)), ("item", .int(c.item)), ("series_name", jsonString(c.seriesName)),
            ("name", jsonString(c.name)), ("lat", .double(c.lat)), ("lon", .double(c.lon)),
            ("km", .double(c.km)), ("at", jsonString(c.at.description)), ("photos", .int(c.photos)),
            ("days", .int(c.days)), ("origins", .array(c.origins.map(jsonString))),
            ("fast_near", .int(c.fastNear)), ("conflict", .bool(c.conflict)),
            ("thin", .bool(c.thin)), ("one_spot", .bool(c.oneSpot)),
        ]))
    }

    /// `_key`: a candidate's name in the answers file, and in the page.
    public static func key(_ c: SeriesCandidate) -> String { "\(c.series):\(c.item)" }

    // -- making one -----------------------------------------------------------------------

    /// `Manifest(account, created, params, coverage, left_out, candidates, format)`, each
    /// candidate as `_row_of` gives it: checked and put into the one form, or `PlanInvalid`.
    public static func make(account: JSONValue, created: JSONValue, params: JSONValue,
                            coverage: JSONValue, leftOut: JSONValue, candidates: JSONValue,
                            format: JSONValue = .int(1)) throws(PlanLoadError) -> SeriesList
    {
        do throws(ManifestValueError) {
            return try made(account: account, created: created, params: params,
                            coverage: coverage, leftOut: leftOut, candidates: candidates,
                            format: format)
        } catch {
            throw .invalid(error.message)
        }
    }

    static func made(account: JSONValue, created: JSONValue, params: JSONValue,
                     coverage: JSONValue, leftOut: JSONValue, candidates: JSONValue,
                     format: JSONValue) throws(ManifestValueError) -> SeriesList
    {
        try checkFormat(format)
        let account = try Manifest.whole(account, "account")
        guard case .array(let rows) = candidates else {
            throw ManifestValueError("candidates must be a list, not \(Py.r(candidates))")
        }
        let created = try Manifest.text(created, "created")
        let params = try paramsOf(params)
        let coverage = try coverageOf(coverage)
        let leftOut = try leftOutOf(leftOut)
        var list: [SeriesCandidate] = []
        for (i, row) in rows.enumerated() { list.append(try candidateOf(row, "candidates[\(i)]")) }
        var seen: Set<String> = []
        for c in list where !seen.insert(key(c)).inserted {  // one answer would stand for two
            throw ManifestValueError("candidates: \(key(c)) is there twice")
        }
        return SeriesList(account: account, created: created, params: params, coverage: coverage,
                          leftOut: leftOut, candidates: list)
    }

    static func checkFormat(_ format: JSONValue) throws(ManifestValueError) {
        guard case .int(Self.format) = format else {
            throw ManifestValueError("format \(Py.r(format)) is not \(Self.format), the one this reads")
        }
    }

    /// `Manifest.load`: what `json()` wrote, or `PlanInvalid` saying what is wrong with it.
    /// Anything else is refused, a number spelt another way included: the list on disk is
    /// the one the owner answered, or it is not.
    public static func load(_ bytes: [UInt8], path: String) throws(PlanLoadError) -> SeriesList {
        try DeepStack.run { () throws(PlanLoadError) in
            let raw = try Manifest.jsonOf(bytes, path: path, what: "manifest")
            do throws(ManifestValueError) {
                return try loaded(raw, path: path)
            } catch {
                throw .invalid("\(path): \(error.message)")
            }
        }
    }

    static func loaded(_ raw: JSONValue, path: String) throws(ManifestValueError) -> SeriesList {
        guard case .object(let o) = raw else {
            throw ManifestValueError("a manifest is a JSON object, not \(Py.typeName(raw))")
        }
        // First, because a later format may have other fields and another hash.
        if let format = o["format"] { try checkFormat(format) }
        _ = try Manifest.fields(raw, storedFields, "the manifest")
        guard case .array(let rows) = o["candidates"]! else {
            throw ManifestValueError("candidates must be a list, not \(Py.r(o["candidates"]!))")
        }
        var given: [JSONValue] = []
        for (i, row) in rows.enumerated() { given.append(Self.row(try candidateOf(row, "candidates[\(i)]"))) }
        let m = try made(account: o["account"]!, created: o["created"]!, params: o["params"]!,
                         coverage: o["coverage"]!, leftOut: o["left_out"]!,
                         candidates: .array(given), format: o["format"]!)
        let same = (try? Manifest.canonical(raw)).map { $0 == (try? Manifest.canonical(.object(m.stored))) }
        guard same == true else {
            throw ManifestValueError("its content is not what its sha256 was taken of; it was "
                                     + "changed after it was written, so build the list again")
        }
        return m
    }

    // -- the field readers ------------------------------------------------------------------

    /// `_candidate_of`: the one reading of a candidate, whichever way it came in.
    static func candidateOf(_ row: JSONValue, _ what: String) throws(ManifestValueError) -> SeriesCandidate {
        let o = try Manifest.fields(row, candidateFields, what)
        let series = try Manifest.whole(o["series"]!, "\(what).series")
        let item = try Manifest.whole(o["item"]!, "\(what).item")
        let seriesName = try Manifest.text(o["series_name"]!, "\(what).series_name")
        let name = try Manifest.text(o["name"]!, "\(what).name")
        // Adding 0.0 makes -0.0 the zero it is.
        let lat = Py.round(try Manifest.number(o["lat"]!, "\(what).lat", low: -90, high: 90), 5) + 0.0
        let lon = Py.round(try Manifest.number(o["lon"]!, "\(what).lon", low: -360, high: 360), 5)
        // A tile's edge reaches past the antimeridian.
        let wrapped = Py.round(SeriesCandidates.wrapLon(lon), 5)
        let km = Py.round(try Manifest.number(o["km"]!, "\(what).km"), 3)
        let at = try atOf(o["at"]!, "\(what).at")
        let photos = try Manifest.whole(o["photos"]!, "\(what).photos", low: 1)
        let days = try Manifest.whole(o["days"]!, "\(what).days", low: 1)
        if days > photos { throw ManifestValueError("\(what).days: \(days) days of \(photos) photos") }
        let origins = try originsOf(o["origins"]!, "\(what).origins")
        let fastNear = try Manifest.whole(o["fast_near"]!, "\(what).fast_near", low: 0)
        var flags: [Bool] = []
        for name in ["conflict", "thin", "one_spot"] {
            guard case .bool(let b) = o[name]! else {
                throw ManifestValueError("\(what).\(name) must be true or false, not \(Py.r(o[name]!))")
            }
            flags.append(b)
        }
        return SeriesCandidate(series: series, item: item, seriesName: seriesName, name: name,
                               lat: lat, lon: wrapped, km: km, at: at, photos: photos, days: days,
                               origins: origins, fastNear: fastNear, conflict: flags[0],
                               thin: flags[1], oneSpot: flags[2])
    }

    static func paramsOf(_ raw: JSONValue) throws(ManifestValueError) -> JSONObject {
        let o = try Manifest.fields(raw, paramFields, "params")
        let speeds = try Manifest.fields(o["speeds"]!, speedFields, "params.speeds")
        var out = JSONObject()
        out["since"] = jsonString(try Manifest.date(o["since"]!, "params.since").description)
        out["until"] = o["until"]! == .null ? .null
            : jsonString(try Manifest.date(o["until"]!, "params.until").description)
        out["radius_km"] = .double(try Manifest.number(o["radius_km"]!, "params.radius_km"))
        out["origins"] = .array(try originsOf(o["origins"]!, "params.origins").map(jsonString))
        out["skip"] = .array(try wholeList(o["skip"]!, "params.skip").map(JSONValue.int))
        var s = JSONObject()
        for k in speedFields { s[k] = .double(try Manifest.number(speeds[k]!, "params.speeds.\(k)")) }
        out["speeds"] = .object(s)
        return out
    }

    static func coverageOf(_ raw: JSONValue) throws(ManifestValueError) -> JSONObject {
        let o = try Manifest.fields(raw, ["tiles_read", "tiles_unread", "recall"], "coverage",
                                    optional: ["skipped"])
        var out = JSONObject()
        for name in ["tiles_read", "tiles_unread"] {
            out[name] = .int(try Manifest.whole(o[name]!, "coverage.\(name)", low: 0))
        }
        var recall = JSONObject()
        for (series, row) in try byID(o["recall"]!, "coverage.recall") {
            recall[series] = .object(try recallOf(row, "coverage.recall[\(series)]"))
        }
        out["recall"] = .object(recall)
        for e in recall.entries {
            if case .object(let row) = e.value, row["no_photo_names"] != nil,
               !SeriesCandidates.airportSeries.contains(Int(Py.text(e.key))!) {
                throw ManifestValueError(
                    "coverage.recall[\(Py.text(e.key))].no_photo_names: only airports have them")
            }
        }
        if let skipped = o["skipped"] {
            var s = JSONObject()
            for (series, n) in try byID(skipped, "coverage.skipped") {
                s[series] = .int(try Manifest.whole(n, "coverage.skipped[\(series)]", low: 0))
            }
            out["skipped"] = .object(s)
        }
        return out
    }

    static func recallOf(_ row: JSONValue, _ what: String) throws(ManifestValueError) -> JSONObject {
        let o = try Manifest.fields(row, recallFields, what, optional: ["name", "no_photo_names"])
        guard case .object(let given) = o["found"]! else {
            throw ManifestValueError("\(what).found must be an object, not \(Py.r(o["found"]!))")
        }
        var found = JSONObject()
        for (radius, n) in given.entries {
            let km: JSONValue = Py.floatOf(radius).map(JSONValue.double) ?? .string(radius)
            let key = PythonFloat.repr(try Manifest.number(km, "\(what).found, a radius"))
            if found[key] != nil || radius != JSONString(key) {
                throw ManifestValueError(
                    "\(what).found: \(Py.r(.string(radius))) is not a radius, or is there twice")
            }
            found[key] = .int(try Manifest.whole(n, "\(what).found[\(key)]", low: 0))
        }
        var out = JSONObject()
        for name in ["ticked", "located"] {
            out[name] = .int(try Manifest.whole(o[name]!, "\(what).\(name)", low: 0))
        }
        out["found"] = .object(found)
        let noPhoto = try wholeList(o["no_photo"]!, "\(what).no_photo")
        out["no_photo"] = .array(noPhoto.map(JSONValue.int))
        if let name = o["name"] { out["name"] = jsonString(try Manifest.text(name, "\(what).name")) }
        if let raw = o["no_photo_names"] {
            let at = "\(what).no_photo_names"
            var names = JSONObject()
            for (i, name) in try byID(raw, at) { names[i] = jsonString(try Manifest.text(name, "\(at)[\(i)]")) }
            out["no_photo_names"] = .object(names)
            // A name of anything else would be of a thing that nobody has a photo near.
            let ids = Set(noPhoto.map(String.init))
            let others = names.entries.map { Py.text($0.key) }.filter { !ids.contains($0) }
                .sorted { JSONString.pythonLess(JSONString($0), JSONString($1)) }
            if !others.isEmpty {
                throw ManifestValueError("\(at): \(others.joined(separator: ", ")) not in no_photo")
            }
        }
        return out
    }

    static func leftOutOf(_ raw: JSONValue) throws(ManifestValueError) -> JSONObject {
        let o = try Manifest.fields(raw, leftOutFields, "left_out",
                                    optional: ["other_origin", "against_camera"])
        var out = JSONObject()
        for e in o.entries {
            out[e.key] = .int(try Manifest.whole(e.value, "left_out.\(Py.text(e.key))", low: 0))
        }
        return out
    }

    /// `_at`: a photo's own clock, which has no zone, in the one spelling it is hashed in.
    static func atOf(_ v: JSONValue, _ what: String) throws(ManifestValueError) -> Moment {
        let wrong = ManifestValueError(
            "\(what) must be YYYY-MM-DDTHH:MM:SS with no zone, not \(Py.r(v))")
        guard case .string(.text(let s)) = v else { throw wrong }
        let b = Array(s.utf8)
        guard b.count == 19 || b.count == 26 else { throw wrong }
        func digits(_ r: Range<Int>) -> Int? {
            var n = 0
            for i in r {
                guard (0x30...0x39).contains(b[i]) else { return nil }
                n = n * 10 + Int(b[i] - 0x30)
            }
            return n
        }
        guard b[10] == 0x54, b[13] == 0x3A, b[16] == 0x3A,
              let hour = digits(11..<13), let minute = digits(14..<16), let second = digits(17..<19),
              hour < 24, minute < 60, second < 60,
              let day = try? Day.fromisoformat(JSONString(String(decoding: b[0..<10], as: UTF8.self))),
              day.description == String(decoding: b[0..<10], as: UTF8.self) else { throw wrong }
        var micro = 0
        if b.count == 26 {
            guard b[19] == 0x2E, let m = digits(20..<26), m != 0 else { throw wrong }
            micro = m
        }
        return Moment(day, hour: hour, minute: minute, second: second, microsecond: micro)
    }

    static func listed(_ v: JSONValue, _ what: String) throws(ManifestValueError) -> [JSONValue] {
        guard case .array(let items) = v else {
            throw ManifestValueError("\(what) must be a list, not \(Py.r(v))")
        }
        return items
    }

    static func originsOf(_ v: JSONValue, _ what: String) throws(ManifestValueError) -> [String] {
        let items = try listed(v, what)
        var out: [String] = []
        for item in items {
            guard case .string(.text(let s)) = item, origins.contains(s) else {
                out = []
                break
            }
            out.append(s)
        }
        if out.isEmpty || out.count != items.count {
            throw ManifestValueError(
                "\(what) must be some of \(origins.joined(separator: ", ")), not \(Py.r(v))")
        }
        if Set(out).count != out.count { throw ManifestValueError("\(what): \(Py.r(v)) has one twice") }
        return out.sorted { JSONString.pythonLess(JSONString($0), JSONString($1)) }
    }

    static func wholeList(_ v: JSONValue, _ what: String) throws(ManifestValueError) -> [Int] {
        var out: [Int] = []
        for item in try listed(v, what) { out.append(try Manifest.whole(item, what)) }
        if Set(out).count != out.count { throw ManifestValueError("\(what): \(Py.r(v)) has one twice") }
        return out.sorted()
    }

    /// `_by_id`: an object keyed by id, its keys as JSON has them.
    static func byID(_ v: JSONValue, _ what: String) throws(ManifestValueError) -> [(String, JSONValue)] {
        guard case .object(let o) = v else {
            throw ManifestValueError("\(what) must be an object, not \(Py.r(v))")
        }
        var out: [(String, JSONValue)] = []
        var seen: Set<String> = []
        for e in o.entries {
            let number = Py.intOf(e.key) ?? .null
            let name = String(try Manifest.whole(number, "\(what), the id \(Py.r(.string(e.key)))"))
            if seen.contains(name) || e.key != JSONString(name) {
                throw ManifestValueError("\(what): \(Py.r(.string(e.key))) is not an id, or is there twice")
            }
            seen.insert(name)
            out.append((name, e.value))
        }
        return out
    }

    // -- the page, and what came back from it -----------------------------------------------

    /// `render_page`: the review page, one file that loads nothing, sends nothing and links
    /// to nothing, with the list in it by `escape_data`.
    public func renderPage() throws -> String {
        try Manifest.fillPage(template: PageTemplate.review, data: .object(stored))
    }

    /// `read_answers_said` on the bytes of an answers file: what the owner answered about
    /// this list by `(series, item)`, the SHA-256 of the bytes, and the owner's replies by
    /// the item each one answered. An item not in the file was not answered and is not
    /// here: blank never becomes "no". A file that answers another list, is for another
    /// account, or holds anything the page does not write is `PlanInvalid`.
    public func readAnswers(_ bytes: [UInt8], path: String) throws(PlanLoadError) -> SeriesAnswers {
        try Manifest.checkSize(bytes, path: path, what: "answers file", limit: Self.maxAnswersBytes)
        let sha = sha256
        let list = self
        return try DeepStack.run { () throws(PlanLoadError) in
            let raw = try Manifest.jsonOf(bytes, path: path, what: "answers file")
            do throws(ManifestValueError) {
                return try list.answers(raw, sha256: sha, digest: Digest.sha256Hex(bytes))
            } catch {
                throw .invalid("\(path): \(error.message)")
            }
        }
    }

    func answers(_ raw: JSONValue, sha256: String, digest: String) throws(ManifestValueError) -> SeriesAnswers {
        var known: [String: SeriesObjectKey] = [:]
        for c in candidates { known[Self.key(c)] = SeriesObjectKey(series: c.series, item: c.item) }
        try Manifest.checkAnswersHeader(raw, body: ["answers"], account: account, sha256: sha256,
                                        answersFormat: Self.answersFormat)
        guard case .object(let o) = raw else { throw ManifestValueError("unreachable") }
        guard case .object(let given) = o["answers"]! else {
            throw ManifestValueError("answers must be an object, not \(Py.r(o["answers"]!))")
        }
        var out: [(key: SeriesObjectKey, answer: String)] = []
        for e in given.entries {
            guard let text = e.key.string, let key = known[text] else {
                throw ManifestValueError("answers: \(Py.r(.string(e.key))) is not on this list")
            }
            guard case .string(.text(let a)) = e.value, ["y", "n", "q"].contains(a) else {
                throw ManifestValueError("answers: \(text) must be one of y, n, q, not \(Py.r(e.value))")
            }
            out.append((key, a))
        }
        if let via = o["via"], !Py.eq(via, jsonString("page")), !Py.eq(via, jsonString("chat")) {
            throw ManifestValueError("via must be page or chat, not \(Py.r(via))")
        }
        let rows = o["said"] ?? .array([])
        try Self.saidRows(rows, Set(known.keys))
        var said: [(key: SeriesObjectKey, texts: [String])] = []
        if case .array(let items) = rows {
            for row in items {
                guard case .object(let r) = row, case .string(.text(let text)) = r["text"]!,
                      case .array(let keys) = r["items"]! else { continue }
                for k in keys {
                    guard case .string(.text(let name)) = k, let key = known[name] else { continue }
                    if let i = said.firstIndex(where: { $0.key == key }) {
                        said[i].texts.append(text)
                    } else {
                        said.append((key, [text]))
                    }
                }
            }
        }
        return SeriesAnswers(answers: out, sha256: digest, said: said)
    }

    /// `_said_rows`: each reply with the items it answered, each of them on this list (its
    /// answer may have been cleared since).
    static func saidRows(_ raw: JSONValue, _ known: Set<String>) throws(ManifestValueError) {
        guard case .array(let rows) = raw else {
            throw ManifestValueError("said must be a list, not \(Py.r(raw))")
        }
        for (n, row) in rows.enumerated() {
            let what = "said[\(n)]"
            let r = try Manifest.fields(row, ["text", "items"], what)
            if let problem = Said.problem(r["text"]!) {
                throw ManifestValueError("\(what): the reply cannot be kept: \(problem)")
            }
            guard case .array(let items) = r["items"]!, !items.isEmpty,
                  Set(items.map { Py.str($0) }).count == items.count else {
                throw ManifestValueError("\(what).items must be a list of the items it answered, each once")
            }
            for key in items {
                guard case .string(let k) = key, let name = k.string, known.contains(name) else {
                    throw ManifestValueError("\(what).items: \(Py.r(key)) is not on this list")
                }
            }
        }
    }
}

/// What `read_answers_said` gives: the answers in the file's order, the SHA-256 of its
/// bytes, and the owner's replies by the item each one answered.
public struct SeriesAnswers: Sendable {
    public let answers: [(key: SeriesObjectKey, answer: String)]
    public let sha256: String
    public let said: [(key: SeriesObjectKey, texts: [String])]

    /// The answers by item, as `load_answers` gives them.
    public var byItem: [SeriesObjectKey: String] {
        Dictionary(answers.map { ($0.key, $0.answer) }, uniquingKeysWith: { _, b in b })
    }

    /// The replies by item, as `read_said` gives them.
    public var saidByItem: [SeriesObjectKey: [String]] {
        Dictionary(said.map { ($0.key, $0.texts) }, uniquingKeysWith: { _, b in b })
    }
}

func jsonString(_ s: String) -> JSONValue { .string(JSONString(s)) }

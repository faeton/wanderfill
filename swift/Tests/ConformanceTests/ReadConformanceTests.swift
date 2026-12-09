import Foundation
import Testing
@testable import WanderModel
@testable import WanderRead

/// Phase 2's read fixtures (docs/swift-rebuild.md, section 7): each read of the Python
/// client, run in Swift against a transport that answers as Python's was answered. The
/// same requests in the same groups, and the same value or the same error.
///
/// Recorded by `tests/conformance_reads.py`.

// -- helpers ----------------------------------------------------------------------------

func array(_ v: JSONValue?) -> [JSONValue] {
    if case .array(let a) = v { return a }
    return []
}

func int(_ v: JSONValue?) -> Int? {
    if case .int(let n) = v { return n }
    return nil
}

func str(_ s: String) -> JSONValue { .string(JSONString(s)) }

func b64(_ v: JSONValue?) -> [UInt8] {
    [UInt8](Data(base64Encoded: text(v) ?? "") ?? Data())
}

/// Equal as Python sets are: each element of one in the other, and as many.
func sameSet(_ a: [JSONValue], _ b: [JSONValue]) -> Bool {
    a.count == b.count && a.allSatisfy { x in b.contains { Py.eq(x, $0) } }
}

/// A dict key as `json.dumps` writes it.
func keyText(_ v: JSONValue) -> String {
    switch v {
    case .string(let s): return Py.text(s)
    case .bool(let b): return b ? "true" : "false"
    case .null: return "null"
    default: return Py.repr(v)
    }
}

let fixedNow = "2026-01-01T00:00:00+00:00"
let fixedClock = ReadClock(nowISO: { fixedNow }, today: { Day(2026, 1, 1) })

func scratch() -> String {
    let dir = NSTemporaryDirectory() + "wanderfill-conformance-\(UUID().uuidString)"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    return dir
}

/// An exception Python's transport raised, as the error Swift's raises.
func raised(_ r: JSONObject) -> ReadError {
    let type = text(r["type"]) ?? "", message = text(r["message"]) ?? ""
    switch type {
    case "ApiError": return ReadError(.api, message, action: text(r["action"]))
    case "VerificationFailed": return ReadError(.unproven, message, action: text(r["action"]))
    case "AuthError": return ReadError(.auth, message)
    case "TransportError": return ReadError(.transport, message)
    case "UnreadableAnswer": return ReadError(.unreadable, message)
    default:
        // A ValueError is what a strict read takes for "not JSON", whatever its own name.
        let valueError = r["value_error"] == .bool(true)
        return ReadError(valueError ? .unreadable : .local, message, pythonType: type)
    }
}

/// Answers as the recorded trace says, and notes anything asked for out of turn.
final class ScriptedTransport: ReadTransporting, @unchecked Sendable {
    struct Call {
        let action: String
        let body: String
        let reply: JSONValue?
        let raises: JSONObject?
    }

    let lang: String
    private let lock = NSLock()
    private var groups: [(batch: Bool, calls: [Call])]
    private var _problems: [String] = []
    let raisedErrors: [(type: String, message: String)]

    init(trace: [JSONValue], lang: String) {
        self.lang = lang
        var errors: [(String, String)] = []
        groups = trace.map { g in
            let group = obj(g)
            return (group["batch"] == .bool(true), array(group["calls"]).map { c in
                let call = obj(c)
                var raises: JSONObject?
                if case .object(let r)? = call["raises"] {
                    raises = r
                    errors.append((text(r["type"]) ?? "", text(r["message"]) ?? ""))
                }
                return Call(action: text(call["action"]) ?? "", body: text(call["body"]) ?? "",
                            reply: call["reply"], raises: raises)
            })
        }
        raisedErrors = errors
    }

    var problems: [String] {
        lock.withLock {
            _problems + (groups.isEmpty ? [] : ["not asked for: "
                + groups.flatMap(\.calls).map { "\($0.action) \($0.body)" }.joined(separator: "; ")])
        }
    }

    func send(_ endpoint: ReadEndpoint) async throws(ReadError) -> JSONValue {
        let found: Call? = lock.withLock {
            guard !groups.isEmpty else { return nil }
            let wanted = { (c: Call) in c.action == endpoint.action && c.body == endpoint.body }
            let i = groups[0].batch ? groups[0].calls.firstIndex(where: wanted)
                : (wanted(groups[0].calls[0]) ? 0 : nil)
            guard let i else { return nil }
            let call = groups[0].calls.remove(at: i)
            if groups[0].calls.isEmpty { groups.removeFirst() }
            return call
        }
        guard let found else {
            lock.withLock { _problems.append("asked out of turn: \(endpoint.action) \(endpoint.body)") }
            throw ReadError(.local, "the script has no such request", pythonType: "Diverged")
        }
        if let r = found.raises { throw raised(r) }
        return found.reply ?? .null
    }
}

// -- one read, as JSON --------------------------------------------------------------------

func byID(_ rows: [(id: Int, row: JSONValue)]) -> JSONValue {
    var o = JSONObject()
    for (id, row) in rows { o[String(id)] = row }
    return .object(o)
}

func visitsJSON(_ visits: [Visit]) -> JSONValue { .array(visits.map { .object($0.wire) }) }

enum Outcome {
    case value(JSONValue)
    case set([JSONValue])
}

struct Untyped: Error { let why: String }

/// Call one method of the Python client's reads in Swift, with the fixture's arguments.
func call(_ method: String, _ args: JSONObject, _ reads: Reads, _ cached: CachedReads?)
    async throws -> Outcome
{
    func need(_ key: String) throws -> Int {
        guard let n = int(args[key]) else { throw Untyped(why: "\(method): \(key) is not an int") }
        return n
    }
    func ints(_ v: JSONValue?) throws -> [Int] {
        try array(v).map { v in
            guard let n = int(v) else { throw Untyped(why: "\(method): a region that is not an int") }
            return n
        }
    }
    func ids(_ s: Set<Int>) -> Outcome { .set(s.map(JSONValue.int)) }

    switch method {
    case "status": return .value(try await reads.status())
    case "status_quick": return .value(try await reads.statusQuick())
    case "settings": return .value(try await reads.settings())
    case "profile": return .value(try await reads.profile(try need("profile_id")))
    case "account_id": return .value(.int(try await reads.accountID()))
    case "home_regions": return .value(.array(try await reads.homeRegions().map(JSONValue.int)))
    case "regions":
        if let cached { return .value(byID(try await cached.regions())) }
        return .value(byID(try await reads.regions()))
    case "megaregions": return .value(try await reads.megaregions())
    case "countries": return .value(.array(try await reads.countries()))
    case "yes_scores":
        let today = try text(args["today"]).map { try Day.fromisoformat(JSONString($0)) }
        var out = JSONObject()
        for s in try await reads.yesScores(today: today, undated: try need("undated")) {
            out[keyText(s.countryID)] = .object(JSONObject([
                ("country", s.country), ("last_year", s.lastYear.map(JSONValue.int) ?? .null),
                ("yes", .int(s.yes)), ("visited", .bool(s.visited)), ("undated", .bool(s.undated)),
            ]))
        }
        return .value(.object(out))
    case "visited_region_ids":
        if args["strict"] == .bool(true) { return ids(try await reads.visitedRegionIDs()) }
        return .set(try await reads.visitedRegionIDsLoose())
    case "visited_dare_ids":
        if args["strict"] == .bool(true) { return ids(try await reads.visitedDareIDs()) }
        return .set(try await reads.visitedDareIDsLoose())
    case "visited_country_ids": return .set(try await reads.visitedCountryIDsLoose())
    case "region_years": return .value(byID(try await reads.regionYears()))
    case "visits_for_region":
        return .value(visitsJSON(try await reads.visitsForRegion(try need("region"))))
    case "visits_for_regions":
        let regions = try ints(args["regions"])
        let got: [(region: Int, visits: [Visit])]
        if let cached {
            var summaries: [Int: JSONValue]?
            if case .object(let s)? = args["summaries"] {
                summaries = [:]
                for e in s.entries { summaries![Int(Py.text(e.key))!] = e.value }
            }
            got = try await cached.visitsForRegions(regions, summaries: summaries,
                                                    account: int(args["account"]))
        } else {
            got = try await reads.visitsForRegions(regions)
        }
        var out = JSONObject()
        for (region, visits) in got { out[String(region)] = visitsJSON(visits) }
        return .value(.object(out))
    case "region_at":
        guard case .double(let lat)? = args["lat"], case .double(let lon)? = args["lon"] else {
            throw Untyped(why: "region_at: a coordinate that is not a float")
        }
        return .value(try await reads.regionAt(lat: lat, lon: lon))
    case "kye": return .value(try await reads.kye())
    case "kye_ticked": return ids(try await reads.kyeTicked())
    case "tcc":
        var out = JSONObject()
        for (id, row) in try await reads.tcc() { out[String(id)] = .object(row) }
        return .value(.object(out))
    case "visited_tcc_ids": return ids(try await reads.visitedTCCIDs())
    case "trip_listing":
        let span = array(args["span"]).compactMap(text)
        guard span.count == 2 else { throw Untyped(why: "trip_listing: a span that is not two dates") }
        var out = JSONObject()
        for (year, trips) in try await reads.tripListing(from: span[0], to: span[1]) {
            out[String(year)] = .array(trips)
        }
        return .value(.object(out))
    case "trips_for_year": return .value(try await reads.tripsForYear(try need("year")))
    case "trip": return .value(try await reads.trip(try need("trip_id")))
    case "series_list": return .value(try await reads.seriesList())
    case "series_tick_counts":
        var out = JSONObject()
        for (id, n) in try await reads.seriesTickCountsByID().sorted(by: { $0.key < $1.key }) {
            out[String(id)] = .int(n)
        }
        return .value(.object(out))
    case "series": return .value(try await reads.series(try need("series_id")))
    case "series_ticked": return ids(try await reads.seriesTicked(try need("series_id")))
    case "snapshot":
        let regions: [Int]? = args["regions"] == .null ? nil : try ints(args["regions"])
        return .value(.object(try await reads.snapshot(regions: regions,
                                                       tcc: args["tcc"] == .bool(true))))
    case "_visits_strict":
        return .value(visitsJSON(try await reads.visitsStrict(try need("region"))))
    case "_dare_strict": return ids(try await reads.visitedDareIDs())
    default: throw Untyped(why: "no Swift counterpart of \(method)")
    }
}

/// Whether Swift's outcome is Python's. An error Python fell into by accident (a
/// `KeyError` on a reply of another shape) is one Swift must refuse too, as `malformed`.
func judge(_ got: Result<Outcome, ReadError>, _ want: JSONObject,
           raisedByTransport: [(type: String, message: String)]) -> String?
{
    switch got {
    case .success(let outcome):
        guard let value = want["value"] else {
            return "returned, where Python raised \(text(want["error"]) ?? "?"): "
                + (text(want["message"]) ?? "")
        }
        switch outcome {
        case .value(let v):
            return Py.eq(v, value) ? nil : "swift  \(Py.r(v))\n python \(Py.r(value))"
        case .set(let s):
            return sameSet(s, array(value)) ? nil
                : "swift  \(Py.r(.array(s)))\n python \(Py.r(value))"
        }
    case .failure(let error):
        guard let type = text(want["error"]), let message = text(want["message"]) else {
            return "raised \(error.pythonType): \(error.message), where Python returned"
        }
        let propagated = raisedByTransport.contains { $0.type == type && $0.message == message }
        if want["accidental"] == .bool(true) && !propagated {
            return error.kind == .malformed ? nil
                : "raised \(error.pythonType): \(error.message), where Python fell over a reply "
                    + "(\(type): \(message))"
        }
        return error.pythonType == type && error.message == message ? nil
            : "swift  \(error.pythonType): \(error.message)\n python \(type): \(message)"
    }
}

// -- the fixtures -------------------------------------------------------------------------

@Test func readRequests() async throws {
    var m = Mismatches("read_request")
    var untyped: [String] = []
    var methods = Set<String>()
    for row in try rows("read_request") {
        let input = obj(row["in"]), out = obj(row["out"])
        let method = text(input["method"]) ?? ""
        methods.insert(method)
        let transport = ScriptedTransport(trace: array(out["trace"]), lang: text(input["lang"]) ?? "en")
        let reads = Reads(transport: transport, clock: fixedClock)
        var cached: CachedReads?
        var root: String?
        if case .object(let cache)? = input["cache"] {
            root = scratch()
            for e in obj(cache["files"]).entries {
                _ = FileManager.default.createFile(atPath: root! + "/" + Py.text(e.key),
                                                   contents: Data(b64(e.value)))
            }
            cached = CachedReads(live: reads, cache: ReadCache(
                root: root!, refresh: cache["refresh"] == .bool(true), nowISO: { fixedNow }))
        }
        defer { if let root { try? FileManager.default.removeItem(atPath: root) } }

        let got: Result<Outcome, ReadError>
        do {
            got = .success(try await call(method, obj(input["args"]), reads, cached))
        } catch let error as ReadError {
            got = .failure(error)
        } catch let error as Untyped {
            untyped.append(error.why)
            continue
        }
        let shown = "\(method) \(Py.r(input["args"] ?? .null))"
        if let why = judge(got, obj(out["result"]), raisedByTransport: transport.raisedErrors) {
            m.check(false, "\(shown)\n \(why)")
            continue
        }
        m.check(transport.problems.isEmpty, "\(shown)\n \(transport.problems.joined(separator: "\n "))")

        if let cached, let root {
            let after = obj(out["cache_after"])
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root))?
                .filter { !$0.hasPrefix(".") }.sorted() ?? []
            let wanted = obj(after["files"])
            m.check(names == wanted.entries.map { Py.text($0.key) }.sorted(),
                    "\(shown): cache files \(names)")
            for e in wanted.entries {
                let mine = FileManager.default.contents(atPath: root + "/" + Py.text(e.key))
                    .flatMap { try? JSONParser.parse([UInt8]($0)) }
                let theirs = try? JSONParser.parse(b64(e.value))
                m.check(mine != nil && theirs != nil && Py.eq(mine!, theirs!),
                        "\(shown): \(Py.text(e.key)) holds \(mine.map(Py.r) ?? "nothing"), "
                            + "python's \(theirs.map(Py.r) ?? "nothing")")
            }
            let notes = array(after["notes"]).compactMap(text)
            m.check(cached.cache.notes == notes, "\(shown): notes \(cached.cache.notes) vs \(notes)")
            m.check(.bool(cached.cache.servedCatalogue) == after["served_catalogue"],
                    "\(shown): served_catalogue")
        }
    }
    m.report()
    #expect(untyped.isEmpty, "arguments Swift's types cannot hold: \(untyped)")
    #expect(methods.count >= 20, "\(methods.count) methods recorded")
}

/// The endpoint a recorded action and its fields name.
func endpoint(_ action: String, _ fields: JSONObject, lang: String) -> ReadEndpoint? {
    let simple: [ReadEndpoint] = [.status, .statusQuick, .settings, .regionsList, .megaregions,
                                  .slowApp, .visitedRegionIDs, .visitedDareIDs,
                                  .visitedCountryIDs, .kye, .seriesList]
    if let e = simple.first(where: { $0.action == action }), fields.count == 0 { return e }
    switch action {
    case "profile/get-profile-data": return int(fields["profile_id"]).map(ReadEndpoint.profile)
    case "quickEnter/get-regions": return int(fields["megaregion"]).map(ReadEndpoint.regionsOfMega)
    case "quickEnter/get-visits-to-region":
        return int(fields["region"]).map(ReadEndpoint.visitsToRegion)
    case "trips/get-trips-for-year-app": return int(fields["year"]).map(ReadEndpoint.tripsForYear)
    case "trips/get-trip": return int(fields["trip_id"]).map(ReadEndpoint.trip)
    case "series/get-series-with-group":
        return text(fields["group"]) == "all" && fields.count == 1 ? .seriesTickCounts : nil
    case "V2/":
        // Some of Python's transport tests leave `type` and `lang` out of a series read.
        guard text(fields["action"]) == "getData", let id = int(fields["id"]) else { return nil }
        return .seriesSingle(id, lang: text(fields["lang"]) ?? lang)
    default: return nil
    }
}

final class ScriptedWire: Wire, @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [WireAnswer]
    private(set) var requests: [WireRequest] = []
    private(set) var pauses: [Double] = []

    init(_ answers: [JSONValue]) {
        self.answers = answers.map { a in
            let answer = obj(a)
            if let words = text(answer["message"]), answer["error"] != nil { return .failed(words) }
            // A scripted body is handed over as it "came": nothing has inflated it.
            let body = b64(answer["body"])
            return .response(status: int(answer["status"]) ?? 0,
                             reason: text(answer["reason"]) ?? "OK",
                             location: text(answer["location"]), body: body,
                             received: body.count)
        }
    }

    func post(_ request: WireRequest) async -> WireAnswer {
        lock.withLock {
            requests.append(request)
            return answers.isEmpty ? .failed("the script has no more answers") : answers.removeFirst()
        }
    }

    func pause(_ seconds: Double) { lock.withLock { pauses.append(seconds) } }
}

@Test func transportReads() async throws {
    var m = Mismatches("transport_read")
    for row in try rows("transport_read") {
        let input = obj(row["in"]), out = obj(row["out"])
        let action = text(input["action"]) ?? "", fields = obj(input["fields"])
        let lang = text(input["lang"]) ?? "en", token = text(input["token"]) ?? ""
        let shown = "\(action) \(Py.r(input["answers"] ?? .null))"
        guard let endpoint = endpoint(action, fields, lang: lang) else {
            m.check(false, "\(shown): no endpoint for \(Py.r(.object(fields)))")
            continue
        }
        let wire = ScriptedWire(array(input["answers"]))
        let transport = try ReadTransport(
            token: token, lang: lang, retries: int(input["retries"]) ?? 3, wire: wire,
            limiter: RateLimiter(minInterval: 0), pause: { wire.pause($0) })
        let got: Result<Outcome, ReadError>
        do { got = .success(.value(try await transport.send(endpoint))) } catch { got = .failure(error) }
        if let why = judge(got, obj(out["result"]), raisedByTransport: []) {
            m.check(false, "\(shown)\n \(why)")
            continue
        }
        if case .failure(let error) = got {
            m.check(!error.message.contains(token), "\(shown): the token is in the error")
        }

        // The same requests: address, headers, body. Python's tests leave `lang` out of a
        // series read that the client always sends with it.
        let wanted = array(out["requests"]).map(obj)
        m.check(wire.requests.count == wanted.count,
                "\(shown): \(wire.requests.count) requests, python \(wanted.count)")
        for (mine, theirs) in zip(wire.requests, wanted) {
            var headers = JSONObject()
            for (k, v) in mine.headers.sorted(by: { $0.key.lowercased() < $1.key.lowercased() }) {
                headers[k.lowercased()] = str(v == ReadTransport.userAgent ? "{user-agent}" : v)
            }
            // A series read is always sent whole. Where the test sent less, the body is
            // compared with what Python sends for the whole of it.
            var body = text(theirs["body"]) ?? ""
            if action == "V2/", fields.count < 4 {
                body = "action=getData&type=seriesSingle&id=\(int(fields["id"]) ?? 0)&lang=\(lang)"
                    + "&token=\(token)"
            }
            m.check(mine.url == text(theirs["url"]) && Py.eq(.object(headers), theirs["headers"] ?? .null)
                    && String(decoding: mine.body, as: UTF8.self) == body,
                    "\(shown): sent \(mine.url) \(Py.r(.object(headers))) "
                        + String(decoding: mine.body, as: UTF8.self))
        }
        let pauses = array(out["sleeps"])
        m.check(Py.eq(.array(wire.pauses.map(JSONValue.double)), .array(pauses)),
                "\(shown): pauses \(wire.pauses)")
        let traffic = array(out["traffic"])
        m.check(.int(transport.traffic.requests) == traffic[0]
                && .int(transport.traffic.wireBytes) == traffic[1], "\(shown): traffic")
    }
    m.report()
}

@Test func visitRows() throws {
    var m = Mismatches("visit_row")
    for row in try rows("visit_row") {
        let input = obj(row["in"]), out = obj(row["out"])
        let raw = input["raw"] ?? .null
        guard let region = int(input["region"]) else {
            m.check(false, "a region that is not an int: \(Py.r(input["region"] ?? .null))")
            continue
        }
        let shown = Py.r(raw)
        do {
            let visit = try Parse.visit(raw, region: region, action: "quickEnter/get-visits-to-region")
            m.check(out["visit"].map { Py.eq(.object(visit.wire), $0) } ?? false,
                    "\(shown)\n swift  \(Py.r(.object(visit.wire)))\n python "
                        + (out["visit"].map(Py.r) ?? text(out["message"]) ?? ""))
        } catch {
            m.check(out["visit"] == nil && error.kind == .malformed,
                    "\(shown): \(error.message), python \(out["visit"].map(Py.r) ?? "raised")")
        }
        if out["problem_error"] == nil {
            let problem = Parse.rowProblem(raw).map(str) ?? .null
            m.check(Py.eq(problem, out["problem"] ?? .null),
                    "\(shown)\n swift  \(Py.r(problem))\n python \(Py.r(out["problem"] ?? .null))")
        }
    }
    m.report()
}

@Test func strictLists() throws {
    var m = Mismatches("strict_list")
    for row in try rows("strict_list") {
        let input = obj(row["in"]), out = obj(row["out"])
        let args = array(input["args"])
        let action = text(args[0]) ?? "", fn = text(input["fn"]) ?? ""
        let got: Result<Outcome, ReadError>
        do {
            let ids: Set<Int>
            switch fn {
            case "strict_ids": ids = try Parse.strictIDs(action, args[1])
            case "series_ticks": ids = try Parse.seriesTicks(action, args[1])
            default: ids = try Parse.seriesItems(action, args[1])
            }
            got = .success(.set(ids.map(JSONValue.int)))
        } catch {
            got = .failure(error)
        }
        if let why = judge(got, out, raisedByTransport: []) {
            m.check(false, "\(fn) \(Py.r(args[1]))\n \(why)")
        } else {
            m.check(true, "")
        }
    }
    m.report()
}

@Test func smallReadFunctions() throws {
    var m = Mismatches("read_fn")
    for row in try rows("read_fn") {
        let input = obj(row["in"]), out = obj(row["out"])
        let args = array(input["args"]), fn = text(input["fn"]) ?? ""
        let got: JSONValue
        switch fn {
        case "yes_delta":
            let today = try text(args[2]).map { try Day.fromisoformat(JSONString($0)) }
                ?? Day(2026, 1, 1)
            got = .int(yesDelta(current: int(args[0])!, year: int(args[1])!, today: today))
        case "summary_of":
            got = ReadCache.summary(of: args[0]).map(JSONValue.array) ?? .null
        default:
            got = str(ReadCache.ageWords(Stamp.parse(text(args[0])!)!, Stamp.parse(text(args[1])!)!))
        }
        m.check(out["value"].map { Py.eq(got, $0) } ?? false,
                "\(fn) \(Py.r(.array(args))): \(Py.r(got)) vs \(Py.r(out["value"] ?? .null))")
    }
    m.report()
}

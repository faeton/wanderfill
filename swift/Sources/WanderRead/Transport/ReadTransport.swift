import Foundation
import WanderModel

/// What the read client asks of a transport: one endpoint of the closed list, and the JSON
/// it answered. The live transport posts it; a test's answers from a script.
protocol ReadTransporting: Sendable {
    var lang: String { get }
    func send(_ endpoint: ReadEndpoint) async throws(ReadError) -> JSONValue
}

/// Keeps requests apart (`RateLimiter` in `api/transport.py`). Reads are paced at 0.03 s:
/// they are not what gets an account suspended, and on a slow link the cost is latency.
/// The writes' 0.15 s is WanderWrite's.
package final class RateLimiter: @unchecked Sendable {
    package let minInterval: Double
    private let lock = NSLock()
    private var next: ContinuousClock.Instant?

    package init(minInterval: Double) { self.minInterval = minInterval }

    /// Waits for this caller's turn. Each caller is given its own moment under the lock,
    /// so two at once are still `minInterval` apart.
    package func wait() async {
        let now = ContinuousClock.now
        let at = lock.withLock { () -> ContinuousClock.Instant in
            let at = max(now, next ?? now)
            next = at + .seconds(minInterval)
            return at
        }
        if at > now { try? await Task.sleep(until: at, clock: .continuous) }
    }
}

/// What the network has cost so far (`Traffic`): a read-only command says what it spent.
package final class Traffic: @unchecked Sendable {
    private let lock = NSLock()
    private var counted = (requests: 0, wireBytes: 0, unmeasured: 0, seconds: 0.0)
    /// Called for every request as it completes, for `--verbose`.
    package var onRequest: (@Sendable (_ action: String, _ wire: Int, _ took: Double) -> Void)?

    package init() {}

    package var requests: Int { lock.withLock { counted.requests } }
    /// The bytes of body as they came over the wire, gzip not undone: Python's
    /// `wire_bytes`. For an answer in `unmeasured` it holds the size after inflating,
    /// which is more than came.
    package var wireBytes: Int { lock.withLock { counted.wireBytes } }
    /// How many answers the wire could not size (`WireAnswer.response`'s `received`).
    package var unmeasured: Int { lock.withLock { counted.unmeasured } }

    /// `wire` is the bytes received; `nil` when the wire does not know, and `delivered`,
    /// the size after `URLSession` inflated the body, is counted in its place.
    func add(_ action: String, wire: Int?, delivered: Int, _ took: Double) {
        lock.withLock {
            counted.requests += 1
            counted.wireBytes += wire ?? delivered
            if wire == nil { counted.unmeasured += 1 }
            counted.seconds += took
        }
        onRequest?(action, wire ?? delivered, took)
    }

    /// `network: 3 requests, 1,204 KB on the wire`. Where some answers could not be sized
    /// as they came, the figure is too high and the line says so instead of passing an
    /// inflated size off as bytes on the wire.
    package func summary() -> String {
        let (n, bytes, unmeasured) = lock.withLock {
            (counted.requests, counted.wireBytes, counted.unmeasured)
        }
        let kb = Int((Double(bytes) / 1024).rounded(.toNearestOrEven))
        let head = "network: \(n) request\(n != 1 ? "s" : ""), "
        if unmeasured == 0 { return head + "\(Traffic.grouped(kb)) KB on the wire" }
        return head + "under \(Traffic.grouped(kb)) KB on the wire (\(unmeasured) "
            + "answer\(unmeasured != 1 ? "s" : "") counted after decompression)"
    }

    /// `f"{n:,}"`
    static func grouped(_ n: Int) -> String {
        let digits = Array(String(abs(n)))
        var out = ""
        for (i, d) in digits.enumerated() {
            if i > 0, (digits.count - i) % 3 == 0 { out += "," }
            out.append(d)
        }
        return (n < 0 ? "-" : "") + out
    }
}

/// The two surfaces, for reads (`Transport` in `api/transport.py`).
///
/// A read may be sent again: up to `retries` more times, 1.5 s, 3 s, 4.5 s apart. A
/// redirect is not followed and not retried, and a rejected token (401, 403) is not
/// retried either. There is no write here at all.
final class ReadTransport: ReadTransporting, @unchecked Sendable {
    static let webapi = "https://nomadmania.com/webapi/"
    static let ajax = "https://nomadmania.com/ajax/"
    static let userAgent = Wanderfill.userAgent

    private let token: String
    let lang: String
    let retries: Int
    let wire: any Wire
    /// Where the two surfaces are. Never anything else outside a test: a plain `http://`
    /// base is redirected, and `www.` is a host nothing here has measured.
    private let bases: (webapi: String, ajax: String)
    let limiter: RateLimiter
    let traffic: Traffic
    private let pause: @Sendable (Double) async -> Void

    init(token: String, lang: String = "en", retries: Int = 3, wire: any Wire,
         limiter: RateLimiter = RateLimiter(minInterval: 0.03), traffic: Traffic = Traffic(),
         bases: (webapi: String, ajax: String) = (ReadTransport.webapi, ReadTransport.ajax),
         pause: @escaping @Sendable (Double) async -> Void = { seconds in
             try? await Task.sleep(for: .seconds(seconds))
         }) throws(ReadError)
    {
        guard token.count >= 8 else { throw ReadError(.auth, "no usable token; set NM_TOKEN") }
        self.token = token
        self.lang = lang
        self.retries = retries
        self.wire = wire
        self.limiter = limiter
        self.traffic = traffic
        self.bases = bases
        self.pause = pause
    }

    /// `plain` asks for no compression at all: see `post`.
    func request(for endpoint: ReadEndpoint, plain: Bool = false) -> WireRequest {
        var headers = [
            "Content-Type": "application/x-www-form-urlencoded",
            "User-Agent": Self.userAgent,
            // The catalogue is 173 KB plain and 42 KB gzipped. The body is inflated by its
            // magic bytes, never by what a header says of it.
            "Accept-Encoding": plain ? "identity" : "gzip",
        ]
        switch endpoint.surface {
        case .webapi:
            headers["NMTOKEN"] = token
            headers["LANG"] = lang
            headers["platform"] = "web"
            return WireRequest(url: bases.webapi + endpoint.action, headers: headers,
                               body: Array(endpoint.body.utf8))
        case .ajax:
            // The legacy surface takes the token as a form field, last.
            let body = Form.encode(endpoint.fields + [("token", .text(token))])
            return WireRequest(url: bases.ajax + endpoint.action, headers: headers,
                               body: Array(body.utf8))
        }
    }

    /// `_post(..., idempotent=True)`: the body of the answer, inflated.
    ///
    /// One thing Python does not need: `URLSession` undoes gzip by the header before we
    /// see a byte, so a body that is not gzip under `Content-Encoding: gzip` (a proxy
    /// that decompressed and kept the header) never arrives. A read answered like that
    /// is asked again without compression, where the server sends no such header and a
    /// proxy has nothing to leave behind.
    func post(_ endpoint: ReadEndpoint) async throws(ReadError) -> [UInt8] {
        let url = request(for: endpoint).url
        let attempts = retries + 1
        var last = ""
        var plain = false
        for attempt in 0..<attempts {
            await limiter.wait()
            let started = ContinuousClock.now
            switch await wire.post(request(for: endpoint, plain: plain)) {
            case let .response(status, reason, location, body, received):
                if (200..<300).contains(status) {
                    let took = ContinuousClock.now - started
                    traffic.add(endpoint.action, wire: received, delivered: body.count,
                                Double(took.components.seconds)
                                    + Double(took.components.attoseconds) / 1e18)
                    do {
                        return try Gzip.inflateIfGzip(body)
                    } catch {
                        last = "the answer is gzip that cannot be inflated (\(error))"
                    }
                } else if status == 401 || status == 403 {
                    throw ReadError(.auth, "server rejected the token (\(status))")
                } else if (300..<400).contains(status) {
                    throw ReadError(.transport, "\(url) answered \(status), a redirect to "
                        + "\(Self.redirectHost(of: url, location)). It was not followed, because "
                        + "the request carries the token. A captive portal does this.")
                } else {
                    last = "HTTP Error \(status): \(reason)"
                }
            case .failed(let words):
                last = words
            case .garbled:
                last = "the answer was not in the encoding its header names"
                plain = true
            }
            if attempt < attempts - 1 { await pause(1.5 * Double(attempt + 1)) }
        }
        throw ReadError(.transport, "\(url) failed after \(attempts) attempts: \(last)")
    }

    func send(_ endpoint: ReadEndpoint) async throws(ReadError) -> JSONValue {
        try decoded(try await post(endpoint), for: endpoint)
    }

    /// The body of an answer as JSON, the token taken out, or the refusal it holds.
    ///
    /// An answer can nest a value deeper than a thread's stack can let go of or walk: it is
    /// read, cleaned and, when refused, let go of on `DeepStack`.
    func decoded(_ raw: [UInt8], for endpoint: ReadEndpoint) throws(ReadError) -> JSONValue {
        try DeepStack.run { () throws(ReadError) in try self.decodedHere(raw, for: endpoint) }
    }

    private func decodedHere(_ raw: [UInt8], for endpoint: ReadEndpoint) throws(ReadError) -> JSONValue {
        let action = endpoint.action
        var data: JSONValue
        do {
            data = try JSONParser.loads(raw)
        } catch {
            throw ReadError(.unreadable,
                            "\(action): the answer (\(raw.count) bytes) is not JSON (\(error))")
        }
        // The token never comes back out of here. An answer that echoes it (an error that
        // quotes the request, a debug field) has it taken out before anything downstream
        // can print it, save it or put it in an error.
        if raw.count >= token.utf8.count, String(decoding: raw, as: UTF8.self).contains(token) {
            data = Self.without(token, in: data)
        }
        // The modern API says no in the body, with HTTP 200.
        if endpoint.surface == .webapi, case .object(let o) = data,
           let result = o["result"], Py.eq(result, .string(JSONString("ERROR")))
        {
            let description = o["result_description"].map(Py.str) ?? "unknown"
            throw .api(action, redacted(description))
        }
        return data
    }

    static func without(_ token: String, in value: JSONValue) -> JSONValue {
        func clean(_ s: JSONString) -> JSONString {
            guard let text = s.string, text.contains(token) else { return s }
            return JSONString(text.replacingOccurrences(of: token, with: "<token>"))
        }
        switch value {
        case .string(let s): return .string(clean(s))
        case .array(let a): return .array(a.map { without(token, in: $0) })
        case .object(let o):
            var out = JSONObject()
            for e in o.entries { out[clean(e.key)] = without(token, in: e.value) }
            return .object(out)
        default: return value
        }
    }

    /// The token never leaves in an error's words, whatever a reply echoes back.
    func redacted(_ text: String) -> String {
        text.replacingOccurrences(of: token, with: "<token>")
    }

    /// Which host a redirect names (`_redirect_host`): nothing else of the address is safe
    /// to print, for a portal's address can hold the token it was sent.
    static func redirectHost(of url: String, _ location: String?) -> String {
        guard let location, !location.isEmpty else { return "no address" }
        let base = host(ofAbsolute: url) ?? ""
        let scalars = Array(location.unicodeScalars)
        // A scheme: a letter, then letters, digits, "+", "-", ".", up to a colon.
        var scheme: String?
        if let colon = scalars.firstIndex(of: ":"), colon > 0,
           scalars[0].properties.isAlphabetic, scalars[0].isASCII,
           scalars[..<colon].allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic
               || ("0"..."9").contains($0) || $0 == "+" || $0 == "-" || $0 == ".") })
        {
            scheme = String(String.UnicodeScalarView(scalars[..<colon])).lowercased()
        }
        let rest = scheme == nil ? location
            : String(String.UnicodeScalarView(scalars[(scheme!.unicodeScalars.count + 1)...]))
        guard rest.hasPrefix("//") else {
            // A path of our own host, or an address with no host in it at all.
            if scheme == nil || scheme == "https" { return base.isEmpty ? "no host" : base }
            return "no host"
        }
        let after = rest.dropFirst(2)
        let netloc = String(after.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        if netloc.contains("[") != netloc.contains("]") { return "an address that cannot be read" }
        return hostname(ofNetloc: netloc) ?? "no host"
    }

    private static func host(ofAbsolute url: String) -> String? {
        guard let range = url.range(of: "://") else { return nil }
        let netloc = String(url[range.upperBound...].prefix { $0 != "/" && $0 != "?" && $0 != "#" })
        return hostname(ofNetloc: netloc)
    }

    /// `urlsplit(...).hostname`: no user and password, no port, in lower case.
    private static func hostname(ofNetloc netloc: String) -> String? {
        var host = netloc
        if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]") else { return nil }
            host = String(host[host.index(after: host.startIndex)..<close])
        } else if let colon = host.firstIndex(of: ":") {
            host = String(host[..<colon])
        }
        return host.isEmpty ? nil : host.lowercased()
    }
}

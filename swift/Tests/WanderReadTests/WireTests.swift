import Foundation
import Testing
@testable import WanderModel
@testable import WanderRead

/// The real wire, `URLSession`, against a server on this machine that counts what it is
/// sent (docs/swift-rebuild.md, section 8.1). What the fixtures cannot show: that a
/// redirect is really not followed, that nothing is sent twice, and what arrives of a
/// gzipped body with and without an honest header.
///
/// The server is Python's `http.server` (`WANDERFILL_PYTHON`, the package's venv, or
/// `python3`); without one these tests are skipped. They run on Linux and on macOS, and
/// the two `URLSession`s are not the same code: section 8.1 asks for both.

let wirePython: String? = {
    if let p = ProcessInfo.processInfo.environment["WANDERFILL_PYTHON"] { return p }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    for p in [root.appendingPathComponent(".venv/bin/python").path, "/usr/bin/python3",
              "/usr/local/bin/python3", "/opt/homebrew/bin/python3"]
    where FileManager.default.isExecutableFile(atPath: p) { return p }
    return nil
}()

let serverScript = #"""
import gzip, json, socketserver, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

counts = {}
REPLY = json.dumps({"result": "OK", "ids": [1]}).encode()
BIG = json.dumps({"result": "OK", "ids": list(range(5000))}).encode()
BIG_GZ = gzip.compress(BIG, mtime=0)

class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def answer(self, status, body=b"", headers=()):
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        counts["GET " + self.path] = counts.get("GET " + self.path, 0) + 1
        self.answer(200, b"followed")

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        path = self.path
        if path == "/count":
            return self.answer(200, json.dumps(counts).encode())
        counts[path] = n = counts.get(path, 0) + 1
        kind, _, arg = path.strip("/").partition("/")
        if kind == "echo":
            said = {"headers": {k.lower(): v for k, v in self.headers.items()},
                    "body": body.decode(), "method": self.command}
            return self.answer(200, json.dumps(said).encode())
        if kind == "status":
            return self.answer(int(arg), b"no")
        if kind == "redirect":
            where = "http://%s:%d/echo?token=%s" % (*self.server.server_address, "s3cret-token")
            return self.answer(int(arg), b"<html>moved</html>", [("Location", where)])
        if kind == "gzip":
            if arg == "honest":
                return self.answer(200, gzip.compress(REPLY), [("Content-Encoding", "gzip")])
            if arg == "silent":
                return self.answer(200, gzip.compress(REPLY))
            return self.answer(200, REPLY, [("Content-Encoding", "gzip")])
        if kind == "big":
            # 28,915 bytes of JSON that travel as about 11 KB of gzip.
            if arg.startswith("plain"):
                return self.answer(200, BIG)
            if arg.startswith("chunked"):
                self.send_response(200)
                self.send_header("Content-Encoding", "gzip")
                self.send_header("Transfer-Encoding", "chunked")
                self.end_headers()
                for i in range(0, len(BIG_GZ), 1000):
                    piece = BIG_GZ[i:i + 1000]
                    self.wfile.write(b"%x\r\n" % len(piece) + piece + b"\r\n")
                self.wfile.write(b"0\r\n\r\n")
                return
            return self.answer(200, BIG_GZ, [("Content-Encoding", "gzip")])
        if kind == "flaky":
            return self.answer(500 if n == 1 else 200, REPLY)
        if kind == "proxy":
            # A proxy that decompressed what the server gzipped and kept the header. Asked
            # for no compression, the server sends none and there is no header to keep.
            if self.headers.get("Accept-Encoding") == "identity":
                counts["plain"] = counts.get("plain", 0) + 1
                return self.answer(200, REPLY)
            return self.answer(200, REPLY, [("Content-Encoding", "gzip")])
        if kind == "cut":
            # Says how long the answer is, sends less, and hangs up. Once, with "once".
            if arg.startswith("once") and n > 1:
                return self.answer(200, REPLY)
            self.send_response(200)
            self.send_header("Content-Length", str(len(REPLY)))
            self.end_headers()
            self.wfile.write(REPLY[:5])
            self.wfile.flush()
            self.close_connection = True
            return
        if kind == "refuse":
            # Says no, and echoes everything it was sent: the header and the body.
            said = {"result": "ERROR", "result_description":
                    "bad token %s (%s)" % (self.headers.get("NMTOKEN"), body.decode())}
            return self.answer(200, json.dumps(said).encode())
        self.answer(404)

class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # Not HTTPServer's: it asks for this host's full name, which on a Mac can wait on
        # the resolver for a long time, once for every server a test starts.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", self.server_address[1]

server = Server(("127.0.0.1", 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
"""#

final class WireServer {
    let process = Process()
    let base: String

    init() throws {
        let out = Pipe()
        process.executableURL = URL(fileURLWithPath: wirePython!)
        process.arguments = ["-c", serverScript]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        var line = ""
        while let byte = try out.fileHandleForReading.read(upToCount: 1), byte != Data([0x0A]),
              !byte.isEmpty { line += String(decoding: byte, as: UTF8.self) }
        base = "http://127.0.0.1:\(line)"
    }

    deinit { process.terminate() }

    func counts(_ wire: URLSessionWire) async -> JSONObject {
        guard case let .response(_, _, _, body, _) = await wire.post(
            WireRequest(url: base + "/count", headers: [:], body: [])),
              case .object(let o)? = try? JSONParser.parse(body) else { return JSONObject() }
        return o
    }
}

let headers = ["Content-Type": "application/x-www-form-urlencoded", "NMTOKEN": "synthetic-token-1",
               "LANG": "en", "platform": "web", "Accept-Encoding": "gzip",
               "User-Agent": ReadTransport.userAgent]

@Suite(.enabled(if: wirePython != nil, "no python3 to run the local server"))
struct WireTests {
    @Test func aPostArrivesOnceWithItsHeadersAndItsBody() async throws {
        let server = try WireServer(), wire = URLSessionWire(timeout: 10)
        let answer = await wire.post(WireRequest(url: server.base + "/echo", headers: headers,
                                                 body: Array("region=5&share=0".utf8)))
        guard case let .response(status, _, _, body, _) = answer,
              case .object(let said) = try JSONParser.parse(try Gzip.inflateIfGzip(body))
        else { Issue.record("no answer: \(answer)"); return }
        #expect(status == 200)
        #expect(said["method"] == .string(JSONString("POST")))
        #expect(said["body"] == .string(JSONString("region=5&share=0")))
        guard case .object(let got)? = said["headers"] else { Issue.record("no headers"); return }
        #expect(got["nmtoken"] == .string(JSONString("synthetic-token-1")))
        #expect(got["lang"] == .string(JSONString("en")))
        #expect(got["platform"] == .string(JSONString("web")))
        #expect(got["content-type"] == .string(JSONString("application/x-www-form-urlencoded")))
        #expect(got["user-agent"] == .string(JSONString(ReadTransport.userAgent)))
        #expect(got["cookie"] == nil)
        #expect(got["accept-encoding"] == .string(JSONString("gzip")), "ours, not URLSession's own")
        #expect(await server.counts(wire)["/echo"] == .int(1), "sent once")
    }

    /// urllib and `URLSession` both follow a redirect by default, and resend the headers
    /// to wherever it points: `NMTOKEN` is one of them.
    @Test(arguments: [301, 302, 303, 307, 308])
    func aRedirectIsNotFollowed(code: Int) async throws {
        let server = try WireServer(), wire = URLSessionWire(timeout: 10)
        let answer = await wire.post(WireRequest(url: server.base + "/redirect/\(code)",
                                                 headers: headers, body: Array("a=1".utf8)))
        guard case let .response(status, _, location, _, _) = answer else {
            Issue.record("no answer: \(answer)")
            return
        }
        #expect(status == code)
        #expect(location?.contains("/echo") == true)
        let counts = await server.counts(wire)
        #expect(counts["/redirect/\(code)"] == .int(1))
        #expect(counts.entries.allSatisfy { !Py.text($0.key).contains("echo") },
                "followed: \(Py.r(.object(counts)))")
    }

    /// Through the transport: a redirected read is an error that names the host and
    /// nothing else of the address, and is not sent again.
    @Test func aRedirectedReadSaysTheHostAndNotTheAddress() {
        let said = ReadTransport.redirectHost(
            of: "https://nomadmania.com/webapi/user/status-quick",
            "http://user:s3cret-token@Portal.Example:8080/in?token=s3cret-token")
        #expect(said == "portal.example")
        #expect(ReadTransport.redirectHost(of: "https://nomadmania.com/x", nil) == "no address")
        #expect(ReadTransport.redirectHost(of: "https://nomadmania.com/x", "/login") == "nomadmania.com")
        #expect(ReadTransport.redirectHost(of: "https://nomadmania.com/x", "javascript:void(0)") == "no host")
        #expect(ReadTransport.redirectHost(of: "https://nomadmania.com/x", "http://[bad/")
                == "an address that cannot be read")
    }

    @Test(arguments: [400, 401, 403, 404, 408, 429, 500, 503])
    func aStatusIsAnAnswerAndNotAFailure(code: Int) async throws {
        let server = try WireServer(), wire = URLSessionWire(timeout: 10)
        let answer = await wire.post(WireRequest(url: server.base + "/status/\(code)",
                                                 headers: headers, body: []))
        guard case let .response(status, _, _, _, _) = answer else {
            Issue.record("no answer: \(answer)")
            return
        }
        #expect(status == code)
        #expect(await server.counts(wire)["/status/\(code)"] == .int(1), "the wire never retries")
    }

    @Test func nothingListeningIsAFailureInPlainWords() async throws {
        let wire = URLSessionWire(timeout: 5)
        let answer = await wire.post(WireRequest(url: "http://127.0.0.1:9/echo", headers: headers,
                                                 body: Array("token=s3cret-token".utf8)))
        guard case .failed(let words) = answer else { Issue.record("answered: \(answer)"); return }
        #expect(!words.contains("s3cret") && !words.contains("127.0.0.1"), "\(words)")
    }

    /// Gzip is undone by the magic bytes, never by the header: the tile server sends gzip
    /// without saying so, and the API may too.
    @Test(arguments: ["honest", "silent"])
    func gzipIsInflatedWhateverTheHeaderSays(kind: String) async throws {
        let server = try WireServer(), wire = URLSessionWire(timeout: 10)
        let answer = await wire.post(WireRequest(url: server.base + "/gzip/\(kind)",
                                                 headers: headers, body: []))
        guard case let .response(_, _, _, body, _) = answer else {
            Issue.record("no answer: \(answer)")
            return
        }
        let parsed = try JSONParser.parse(try Gzip.inflateIfGzip(body))
        #expect(Py.eq(parsed, try JSONParser.parse(#"{"result": "OK", "ids": [1]}"#)))
    }

    /// A hotel proxy can decompress a body and leave `Content-Encoding: gzip` on it.
    /// `URLSession` decodes by that header before we see a byte, on Linux (libcurl) and
    /// on Darwin: the body never arrives, and the wire says so as its own case.
    @Test func aHeaderClaimingGzipOverPlainJSONIsItsOwnAnswer() async throws {
        let server = try WireServer(), wire = URLSessionWire(timeout: 10)
        let answer = await wire.post(WireRequest(url: server.base + "/gzip/lying",
                                                 headers: headers, body: []))
        switch answer {
        case .garbled: break
        case let .response(_, _, _, body, _):
            // A URLSession that handed the body over as it came would be fine too.
            #expect(String(decoding: body, as: UTF8.self).contains("\"ids\""))
        case .failed(let words):
            Issue.record("a failure like any other, so the read would not ask again plain: \(words)")
        }
    }

    /// So a read answered like that is asked again with no compression, and is answered.
    @Test func aReadBehindSuchAProxyIsAskedAgainWithoutCompression() async throws {
        let server = try WireServer()
        let pauses = Pauses()
        let transport = try ReadTransport(
            token: "synthetic-token-1", wire: URLSessionWire(timeout: 10),
            limiter: RateLimiter(minInterval: 0),
            bases: (server.base + "/proxy/", server.base + "/proxy/"), pause: { pauses.add($0) })
        let reply = try await transport.send(.visitedRegionIDs)
        #expect(Py.eq(reply, try JSONParser.parse(#"{"result": "OK", "ids": [1]}"#)))
        let asked = await server.counts(URLSessionWire(timeout: 10))
        #expect(asked["/proxy/maps/get-visited-regions-ids-simple"] == .int(2), "\(Py.r(.object(asked)))")
        #expect(asked["plain"] == .int(1), "the second one asked for identity")
        #expect(pauses.all == [1.5])
    }

    /// `test_an_answer_cut_short_is_still_read_again`: half an answer is no answer. It is
    /// not handed on as a short body, and a read is read again.
    @Test func anAnswerCutShortIsAFailureAndTheReadGoesAgain() async throws {
        let server = try WireServer(), wire = URLSessionWire(timeout: 10)
        let answer = await wire.post(WireRequest(url: server.base + "/cut/always",
                                                 headers: headers, body: []))
        if case .response = answer { Issue.record("half an answer was taken for one: \(answer)") }
        let transport = try ReadTransport(
            token: "synthetic-token-1", wire: URLSessionWire(timeout: 10),
            limiter: RateLimiter(minInterval: 0),
            bases: (server.base + "/cut/once/", server.base + "/cut/once/"), pause: { _ in })
        let reply = try await transport.send(.visitedRegionIDs)
        #expect(Py.eq(reply, try JSONParser.parse(#"{"result": "OK", "ids": [1]}"#)))
        let asked = await server.counts(URLSessionWire(timeout: 10))
        #expect(asked["/cut/once/maps/get-visited-regions-ids-simple"] == .int(2))
    }

    /// Found on the owner's Mac on 2026-12-09: Swift printed 406 KB "on the wire" for an
    /// export that Python measured at 127 KB, because `URLSession` had inflated the gzip
    /// before the bytes were counted. What is counted is what came, as Python's `len(raw)`.
    @Test func theBytesOnTheWireAreCountedBeforeGzipIsUndone() async throws {
        let server = try WireServer()
        let plain = 28_915  // json.dumps of the server's BIG
        for (path, compressed) in [("gzip", true), ("plain", false)] {
            let answer = await URLSessionWire(timeout: 10).post(
                WireRequest(url: server.base + "/big/\(path)", headers: headers, body: []))
            guard case let .response(_, _, _, body, received) = answer else {
                Issue.record("no answer: \(answer)")
                continue
            }
            #expect(try Gzip.inflateIfGzip(body).count == plain)
            let got = try #require(received, "a body with its length in the header is sized")
            if compressed {
                #expect(got > 5_000 && got < plain / 2, "\(got) is not the size as sent")
            } else {
                #expect(got == plain)
            }
        }
        let transport = try ReadTransport(
            token: "synthetic-token-1", wire: URLSessionWire(timeout: 10),
            limiter: RateLimiter(minInterval: 0),
            bases: (server.base + "/big/gzip/", server.base + "/big/gzip/"), pause: { _ in })
        _ = try await transport.send(.visitedRegionIDs)
        #expect(transport.traffic.wireBytes < plain / 2 && transport.traffic.unmeasured == 0)
        let line = transport.traffic.summary()
        #expect(line.hasPrefix("network: 1 request, 1") && line.hasSuffix(" KB on the wire"), "\(line)")
    }

    /// A chunked gzip body has no length in its header. With task metrics (Darwin) it is
    /// sized all the same; without them (swift-corelibs-foundation) it is not known, and
    /// the line says the figure is too high instead of calling it bytes on the wire.
    @Test func anAnswerThatCannotBeSizedIsSaidToBeCountedAfterDecompression() async throws {
        let server = try WireServer()
        let transport = try ReadTransport(
            token: "synthetic-token-1", wire: URLSessionWire(timeout: 10),
            limiter: RateLimiter(minInterval: 0),
            bases: (server.base + "/big/chunked/", server.base + "/big/chunked/"), pause: { _ in })
        _ = try await transport.send(.visitedRegionIDs)
        if transport.traffic.unmeasured == 0 {
            #expect(transport.traffic.wireBytes < 28_915 / 2)
        } else {
            #expect(transport.traffic.wireBytes == 28_915)
            #expect(transport.traffic.summary() == "network: 1 request, under 28 KB on the wire "
                + "(1 answer counted after decompression)")
        }
    }

    @Test func aFlakyReadIsReadAgain() async throws {
        let server = try WireServer()
        let transport = try ReadTransport(
            token: "synthetic-token-1", wire: URLSessionWire(timeout: 10),
            limiter: RateLimiter(minInterval: 0),
            bases: (server.base + "/flaky/", server.base + "/flaky/"), pause: { _ in })
        let reply = try await transport.send(.visitedDareIDs)
        #expect(Py.eq(reply, try JSONParser.parse(#"{"result": "OK", "ids": [1]}"#)))
        #expect(transport.traffic.requests == 1, "only the answer that came is counted")
    }

    /// The token is in the header of one surface and the body of the other, and in no
    /// error: a server that echoes it back does not get it printed.
    @Test func theTokenIsInNoErrorWhateverTheServerEchoes() async throws {
        let server = try WireServer()
        let token = "synthetic-token-echoed-0001"
        let transport = try ReadTransport(
            token: token, wire: URLSessionWire(timeout: 10), limiter: RateLimiter(minInterval: 0),
            bases: (server.base + "/refuse/", server.base + "/refuse/"), pause: { _ in })
        for endpoint in [ReadEndpoint.visitedRegionIDs, .seriesSingle(22, lang: "en")] {
            do {
                let reply = try await transport.send(endpoint)
                // The legacy surface has no ERROR convention: its answer is the echo, and
                // the token is out of that too, so nothing downstream can print or keep it.
                #expect(!Py.repr(reply).contains(token) && Py.repr(reply).contains("<token>"))
                let ids = try? Parse.strictIDs(endpoint.action, reply)
                #expect(ids == nil)
                let strict = Reads(transport: transport, redact: transport.redacted)
                do {
                    _ = try await strict.strict(endpoint, "visited")
                    Issue.record("no list, and no error")
                } catch {
                    #expect(!error.message.contains(token), "\(error.message)")
                    #expect(error.message.contains("<token>"))
                }
            } catch {
                #expect(error.kind == .api)
                #expect(!error.message.contains(token), "\(error.message)")
            }
        }
    }
}

final class Pauses: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [Double] = []
    func add(_ s: Double) { lock.withLock { seen.append(s) } }
    var all: [Double] { lock.withLock { seen } }
}

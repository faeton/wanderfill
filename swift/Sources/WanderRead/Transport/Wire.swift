import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The wire: one form POST, sent once, and what came back. Nothing here knows what an
// endpoint means, retries anything, or decides whether a request may be sent again: the
// read transport above it does that for reads, and WanderWrite will for writes, each from
// its own closed list of endpoints. `package`, so an app that links the kit cannot reach
// it (docs/swift-rebuild.md, section 4.2).

/// One request with the token in it, in a header or in the body.
package struct WireRequest: Sendable, Equatable {
    package let url: String
    /// Names as they are sent. `NMTOKEN` is among them on the modern surface.
    package let headers: [String: String]
    package let body: [UInt8]

    package init(url: String, headers: [String: String], body: [UInt8]) {
        self.url = url
        self.headers = headers
        self.body = body
    }
}

package enum WireAnswer: Sendable, Equatable {
    /// The server, or something between us and it, answered. A redirect arrives here with
    /// its status and `location`: it is never followed, because the next request would
    /// carry the token to wherever it points, another host and plain HTTP included.
    ///
    /// `received` is how many bytes of body came over the wire, before any decoding: what
    /// Python counts as `len(raw)`. `nil` when it is not known: `URLSession` inflates a
    /// body under `Content-Encoding: gzip` before we see it, and where it then reports
    /// neither the bytes it received nor a `Content-Length`, `body.count` is the size
    /// after inflating and not this.
    case response(status: Int, reason: String, location: String?, body: [UInt8],
                  received: Int?)
    /// No answer: a timeout, a reset, no route, no name. The words are for a person, and
    /// hold nothing of the request.
    case failed(String)
    /// An answer came and `URLSession` could not undo the encoding its header names: a
    /// body that is not gzip under `Content-Encoding: gzip`, as a proxy leaves it after
    /// decompressing. `URLSession` decodes by the header, on Darwin and on Linux alike
    /// (measured 2026-12-08), before any byte reaches us, so the magic bytes cannot be
    /// asked. What the server did with the request is not known from this.
    case garbled
}

package protocol Wire: Sendable {
    /// One attempt. Never sends twice, never follows a redirect, never decodes the body.
    func post(_ request: WireRequest) async -> WireAnswer
}

/// `URLSession`, configured as section 8.1 says: ephemeral, no cache, no cookies, no
/// credential storage, no waiting for connectivity, a finite timeout, never a background
/// session (which can send a request later, or again, after its outcome was classified).
///
/// The tasks are delegate-driven, not completion-handler ones: on Linux a task with a
/// completion handler follows redirects without asking anybody.
package final class URLSessionWire: Wire, @unchecked Sendable {
    private let session: URLSession
    private let delegate: Delegate

    package init(timeout: Double = 40.0) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 3
        #if canImport(Darwin)
        config.waitsForConnectivity = false
        #endif
        delegate = Delegate()
        session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    package func post(_ request: WireRequest) async -> WireAnswer {
        guard let url = URL(string: request.url) else { return .failed("not an address") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(request.body)
        req.httpShouldHandleCookies = false
        for (name, value) in request.headers { req.setValue(value, forHTTPHeaderField: name) }
        return await withCheckedContinuation { (done: CheckedContinuation<WireAnswer, Never>) in
            let task = session.dataTask(with: req)
            delegate.begin(task, done)
            task.resume()
        }
    }

    /// Collects one task's response and body, and refuses every redirect.
    private final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private struct Pending {
            let done: CheckedContinuation<WireAnswer, Never>
            var body = Data()
            /// A redirect that was refused: its status and where it pointed.
            var redirect: (status: Int, location: String?)?
            /// The body bytes the task metrics say were received, where there are metrics.
            var received: Int?
        }

        private let lock = NSLock()
        private var pending: [Int: Pending] = [:]

        func begin(_ task: URLSessionTask, _ done: CheckedContinuation<WireAnswer, Never>) {
            lock.lock()
            pending[task.taskIdentifier] = Pending(done: done)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            lock.lock()
            pending[task.taskIdentifier]?.redirect =
                (response.statusCode, response.value(forHTTPHeaderField: "Location"))
            lock.unlock()
            completionHandler(nil)  // not followed
        }

        /// Darwin calls this before the task completes. swift-corelibs-foundation never
        /// does (measured 2026-12-09, 6.4.3, where `countOfBytesReceived` stays 0 too),
        /// so Linux falls back to the headers: `wireBytes(_:_:)`.
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didFinishCollecting metrics: URLSessionTaskMetrics) {
            let received = metrics.transactionMetrics.reduce(Int64(0)) {
                $0 + $1.countOfResponseBodyBytesReceived
            }
            lock.lock()
            pending[task.taskIdentifier]?.received = Int(received)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.lock()
            pending[dataTask.taskIdentifier]?.body.append(data)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            lock.lock()
            let state = pending.removeValue(forKey: task.taskIdentifier)
            lock.unlock()
            guard let state else { return }
            if let redirect = state.redirect {
                // Its body is not looked at: a redirect is one by its status alone.
                state.done.resume(returning: .response(
                    status: redirect.status, reason: Self.reason(redirect.status),
                    location: redirect.location, body: [], received: 0))
            } else if let error {
                state.done.resume(returning: Self.isGarbled(error) ? .garbled
                    : .failed(Self.words(error)))
            } else if let http = task.response as? HTTPURLResponse {
                state.done.resume(returning: .response(
                    status: http.statusCode, reason: Self.reason(http.statusCode),
                    location: http.value(forHTTPHeaderField: "Location"),
                    body: [UInt8](state.body),
                    received: Self.wireBytes(measured: state.received, http, state.body.count)))
            } else {
                state.done.resume(returning: .failed("no HTTP response"))
            }
        }

        /// How many bytes of body came over the wire, or `nil` when nothing says.
        ///
        /// The metrics, where there are any and they are not an empty count beside a body.
        /// Without them: a body under no `Content-Encoding` arrived as it is, so its own
        /// length is the answer; an encoded one was inflated before we saw it, and only
        /// its `Content-Length` (the length as sent) still says. A chunked, encoded body
        /// with no metrics is not known, and is not guessed from the inflated size.
        static func wireBytes(measured: Int?, _ http: HTTPURLResponse, _ delivered: Int) -> Int? {
            if let measured, measured > 0 || delivered == 0 { return measured }
            let encoding = (http.value(forHTTPHeaderField: "Content-Encoding") ?? "")
                .trimmingCharacters(in: .whitespaces).lowercased()
            if encoding.isEmpty || encoding == "identity" { return delivered }
            if let length = http.value(forHTTPHeaderField: "Content-Length"),
               let n = Int(length.trimmingCharacters(in: .whitespaces)), n >= 0 { return n }
            return nil
        }

        /// Darwin has codes for it. Linux's libcurl reports it as an unknown error whose
        /// words are curl's own ("Error while processing content unencoding: ...").
        static func isGarbled(_ error: Error) -> Bool {
            let ns = error as NSError
            guard ns.domain == NSURLErrorDomain else { return false }
            if ns.code == NSURLErrorCannotDecodeContentData || ns.code == NSURLErrorCannotDecodeRawData {
                return true
            }
            return ns.localizedDescription.contains("content unencoding")
                || ns.localizedDescription.contains("content encoding")
        }

        /// What failed, without the address: only the kind of failure is for printing.
        static func words(_ error: Error) -> String {
            let ns = error as NSError
            if ns.domain == NSURLErrorDomain {
                switch ns.code {
                case NSURLErrorTimedOut: return "timed out"
                case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "host not found"
                case NSURLErrorCannotConnectToHost: return "could not connect"
                case NSURLErrorNetworkConnectionLost: return "connection lost"
                case NSURLErrorNotConnectedToInternet: return "not connected"
                case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                     NSURLErrorServerCertificateHasBadDate,
                     NSURLErrorServerCertificateNotYetValid,
                     NSURLErrorServerCertificateHasUnknownRoot:
                    return "secure connection failed"
                case NSURLErrorCannotDecodeContentData, NSURLErrorCannotDecodeRawData:
                    return "the answer could not be decoded"
                default: return "network error \(ns.code)"
                }
            }
            return "network error (\(ns.domain) \(ns.code))"
        }

        /// The reason phrase urllib would print. HTTP/2 sends none, so it comes from the
        /// status.
        static func reason(_ status: Int) -> String {
            switch status {
            case 200: return "OK"
            case 204: return "No Content"
            case 301: return "Moved Permanently"
            case 302: return "Found"
            case 303: return "See Other"
            case 304: return "Not Modified"
            case 307: return "Temporary Redirect"
            case 308: return "Permanent Redirect"
            case 400: return "Bad Request"
            case 401: return "Unauthorized"
            case 403: return "Forbidden"
            case 404: return "Not Found"
            case 408: return "Request Timeout"
            case 429: return "Too Many Requests"
            case 500: return "Internal Server Error"
            case 502: return "Bad Gateway"
            case 503: return "Service Unavailable"
            case 504: return "Gateway Timeout"
            default: return ""
            }
        }
    }
}

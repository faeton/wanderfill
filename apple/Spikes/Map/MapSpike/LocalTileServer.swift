// Section 10.3's first fallback: a tile server on 127.0.0.1, inside the app, that fetches a
// NomadMania tile, inflates it by the magic bytes and serves plain protobuf to MapLibre.
//
// `inflate: false` is the probe of the old behaviour instead: it hands MapLibre gzip bytes
// with no Content-Encoding header, to see whether MapLibre inflates them by itself.
//
// HTTP/1.1, GET only, one request per connection, loopback only. Spike code.
import Foundation
import Network
import WanderModel
import zlib

final class LocalTileServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "local-tile-server")
    private var inflate = true
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    /// Starts once and returns the port.
    func start(inflate: Bool) -> UInt16 {
        self.inflate = inflate
        if let port = listener?.port?.rawValue { return port }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let l = try! NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.start(queue: queue)
        ready.wait()
        listener = l
        return l.port!.rawValue
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let data, let head = String(data: data, encoding: .utf8),
                  let path = head.split(separator: " ").dropFirst().first,
                  path.hasPrefix("/tiles/")
            else { return self?.reply(c, 400, Data(), gzipHeader: false) ?? () }
            let url = URL(string: "https://maps.nomadmania.travel\(path)")!
            self.session.dataTask(with: url) { body, response, error in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 502
                guard error == nil, let body, status == 200 else {
                    // An absent tile and a failed one are not the same (R8); for the map a
                    // 404 draws nothing either way, a 502 makes MapLibre try again later.
                    return self.reply(c, status == 404 ? 404 : 502, Data(), gzipHeader: false)
                }
                let bytes = [UInt8](body)
                // What URLSession handed over: if the server's Content-Encoding is honest,
                // URLSession has already decoded it and the magic is gone.
                NSLog("[MapSpike] %@ urlsession gave %@ (%d bytes, Content-Encoding %@)",
                      String(path), Gzip.isGzip(bytes) ? "gzip" : "plain", bytes.count,
                      (response as? HTTPURLResponse)?
                        .value(forHTTPHeaderField: "Content-Encoding") ?? "none")
                if self.inflate {
                    let plain = (try? Gzip.inflateIfGzip(bytes)) ?? []
                    self.reply(c, plain.isEmpty ? 502 : 200, Data(plain), gzipHeader: false)
                } else {
                    let gz = Gzip.isGzip(bytes) ? bytes : gzipped(bytes)
                    self.reply(c, 200, Data(gz), gzipHeader: false)
                }
            }.resume()
        }
    }

    private func reply(_ c: NWConnection, _ status: Int, _ body: Data, gzipHeader: Bool) {
        var head = "HTTP/1.1 \(status) X\r\nContent-Type: application/x-protobuf\r\n"
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var out = Data(head.utf8)
        out.append(body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}

/// gzip-wrap bytes, to rebuild what the tile server used to send.
private func gzipped(_ input: [UInt8]) -> [UInt8] {
    var s = z_stream()
    deflateInit2_(&s, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 16 + 15, 8, Z_DEFAULT_STRATEGY,
                  ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
    var out = [UInt8](repeating: 0, count: Int(deflateBound(&s, UInt(input.count))) + 32)
    var src = input
    let produced = src.withUnsafeMutableBufferPointer { inp in
        out.withUnsafeMutableBufferPointer { o in
            s.next_in = inp.baseAddress
            s.avail_in = uInt(inp.count)
            s.next_out = o.baseAddress
            s.avail_out = uInt(o.count)
            deflate(&s, Z_FINISH)
            return o.count - Int(s.avail_out)
        }
    }
    deflateEnd(&s)
    return Array(out[..<produced])
}

import CZlib

/// Undo gzip by the magic bytes, never by the header (`api/transport.py` `_inflate`).
///
/// Both ways the header lies: the tile server sends gzip without saying so, and a hotel
/// proxy can decompress a body and leave `Content-Encoding: gzip` on it. Trusting the
/// header there makes a write the server applied fail on our side, and an unknown write
/// outcome blocks the journal until a human reconciles it.
public enum Gzip {
    public static func isGzip(_ raw: some Collection<UInt8>) -> Bool {
        var it = raw.makeIterator()
        return it.next() == 0x1F && it.next() == 0x8B
    }

    /// The body, inflated if it starts with the gzip magic, untouched otherwise.
    public static func inflateIfGzip(_ raw: [UInt8]) throws(GzipError) -> [UInt8] {
        isGzip(raw) ? try decompress(raw) : raw
    }

    /// `gzip.decompress`: every member in turn; anything after the last member that is not
    /// another member is an error, except trailing zero bytes, which Python skips.
    public static func decompress(_ input: [UInt8]) throws(GzipError) -> [UInt8] {
        var out: [UInt8] = []
        var offset = 0
        while offset < input.count {
            if input[offset...].allSatisfy({ $0 == 0 }) { break }
            guard isGzip(input[offset...]) else { throw .notGzip }
            let (member, used) = try inflateMember(input, from: offset)
            out.append(contentsOf: member)
            offset += used
        }
        return out
    }

    private static func inflateMember(_ input: [UInt8], from offset: Int)
        throws(GzipError) -> ([UInt8], Int)
    {
        var stream = z_stream()
        // 16 + MAX_WBITS: a gzip header and trailer, checked.
        guard inflateInit2_(&stream, 16 + 15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw .zlib("inflateInit2") }
        defer { inflateEnd(&stream) }

        var out: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        var status: Int32 = Z_OK
        let remaining = input.count - offset
        var consumed = 0
        input.withUnsafeBufferPointer { inBuf in
            stream.next_in = UnsafeMutablePointer(mutating: inBuf.baseAddress! + offset)
            stream.avail_in = uInt(remaining)
            repeat {
                chunk.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(outBuf.count)
                    status = inflate(&stream, Z_NO_FLUSH)
                    out.append(contentsOf: outBuf[0..<(outBuf.count - Int(stream.avail_out))])
                }
            } while status == Z_OK && (stream.avail_in > 0 || stream.avail_out == 0)
            consumed = remaining - Int(stream.avail_in)
        }
        guard status == Z_STREAM_END else {
            throw status == Z_OK || status == Z_BUF_ERROR ? .truncated : .zlib("inflate \(status)")
        }
        return (out, consumed)
    }
}

public enum GzipError: Error, Equatable {
    case notGzip
    case truncated
    case zlib(String)
}

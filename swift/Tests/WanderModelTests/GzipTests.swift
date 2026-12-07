import Testing
@testable import WanderModel

// `gzip.compress(..., mtime=0)` from Python 3.13.
let one: [UInt8] = [31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 203, 72, 205, 201, 201, 87, 0, 0, 246,
                    249, 129, 237, 6, 0, 0, 0]  // b"hello "
let big: [UInt8] = [31, 139, 8, 0, 0, 0, 0, 0, 2, 255, 237, 196, 161, 13, 0, 0, 8, 3, 176, 107,
                    17, 36, 56, 246, 127, 184, 2, 215, 138, 166, 167, 54, 146, 36, 73, 146, 36,
                    73, 146, 62, 59, 34, 116, 86, 113, 136, 19, 0, 0]  // b"tiles" * 1000

@Test func inflatesByMagicBytes() throws {
    #expect(try Gzip.inflateIfGzip(one) == Array("hello ".utf8))
    #expect(try Gzip.inflateIfGzip(big) == Array(String(repeating: "tiles", count: 1000).utf8))
}

@Test func plainBodyIsUntouchedWhateverAHeaderSays() throws {
    let plain = Array(#"{"result":"OK"}"#.utf8)
    #expect(try Gzip.inflateIfGzip(plain) == plain)
}

@Test func everyMemberAsGzipDecompressDoes() throws {
    #expect(try Gzip.decompress(one + one + [0, 0]) == Array("hello hello ".utf8))
}

@Test func truncatedOrTrailingGarbageIsAnError() {
    #expect(throws: GzipError.truncated) { try Gzip.decompress(Array(one.dropLast(5))) }
    #expect(throws: GzipError.notGzip) { try Gzip.decompress(one + [1, 2, 3]) }
}

import Crypto

/// SHA-256 as lowercase hex, from swift-crypto on Linux and Apple alike (CryptoKit is never
/// imported in the core: docs/swift-rebuild.md, R3).
public enum Digest {
    public static func sha256Hex(_ bytes: some Sequence<UInt8>) -> String {
        let d = SHA256.hash(data: Array(bytes))
        return d.map { b in
            let h = String(b, radix: 16)
            return b < 16 ? "0" + h : h
        }.joined()
    }
}

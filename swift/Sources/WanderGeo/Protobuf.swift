import SwiftProtobuf

/// Placeholder until `geo/tiles.py` is ported: the vendored MVT `.proto` and our own
/// geometry command decoder come in phase 2 (docs/swift-rebuild.md, section 10.1). Linked
/// now so the Linux build proves swift-protobuf builds there (phase 0).
enum MVTPlaceholder {
    static let decodingOptions = BinaryDecodingOptions()
}

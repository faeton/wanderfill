/// The order in which CPython 3.13 iterates a set of pairs of ints built by adding them
/// one at a time (`Objects/setobject.c`, `Objects/tupleobject.c`).
///
/// `neighbourhood` in `geo/tiles.py` returns a set, and the resolver walks it. It stops at
/// the first polygon that covers the point and, in `region_extent_km`, at the first tile
/// that failed: so which tiles are asked for before it stops, and which of two regions
/// wins a point exactly on their shared border, follow that order. Following it too keeps
/// Swift asking for the tiles Python asks for.
enum PySetOrder {
    /// `hash(n)` for an int that fits a machine word.
    static func hash(_ n: Int) -> Int {
        let modulus = (1 << 61) - 1
        let h = n >= 0 ? n % modulus : -((-n) % modulus)
        return h == -1 ? -2 : h
    }

    /// `hash((a, b))`: the xxHash-style mix of `tuplehash`.
    static func hash(_ a: Int, _ b: Int) -> UInt64 {
        let p1: UInt64 = 11400714785074694791, p2: UInt64 = 14029467366897019727
        let p5: UInt64 = 2870177450012600261
        var acc = p5
        for item in [a, b] {
            acc = acc &+ UInt64(bitPattern: Int64(hash(item))) &* p2
            acc = (acc << 31) | (acc >> 33)
            acc = acc &* p1
        }
        acc = acc &+ (2 ^ (p5 ^ 3527539))
        return acc == UInt64.max ? 1546275796 : acc
    }

    /// The pairs as `for p in {pairs...}` yields them. No two are equal.
    static func order(_ pairs: [(Int, Int)]) -> [(Int, Int)] {
        typealias Entry = (pair: (Int, Int), hash: UInt64)
        var table = [Entry?](repeating: nil, count: 8)
        var fill = 0
        let linearProbes = 9

        /// `set_insert_clean` and, with no deletions and no equal keys, `set_add_entry`:
        /// the first free slot along the probe sequence.
        func slot(_ table: [Entry?], _ hash: UInt64) -> Int {
            let mask = table.count - 1
            var perturb = hash
            var i = Int(hash & UInt64(mask))
            while true {
                let probes = i + linearProbes <= mask ? linearProbes : 0
                for j in 0...probes where table[i + j] == nil { return i + j }
                perturb >>= 5
                i = Int((UInt64(i) &* 5 &+ 1 &+ perturb) & UInt64(mask))
            }
        }

        for pair in pairs {
            let h = hash(pair.0, pair.1)
            table[slot(table, h)] = (pair, h)
            fill += 1
            if fill * 5 >= (table.count - 1) * 3 {
                // `set_table_resize(so, used * 4)`: the next power of two above that, and
                // every entry put again in the order of the old table.
                var size = 8
                while size <= fill * 4 { size <<= 1 }
                var grown = [Entry?](repeating: nil, count: size)
                for case let entry? in table { grown[slot(grown, entry.hash)] = entry }
                table = grown
            }
        }
        return table.compactMap { $0?.pair }
    }
}

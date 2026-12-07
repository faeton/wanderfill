/// `sorted()` as CPython 3.13 does it, for the comparisons it makes and the order it makes
/// them in.
///
/// The result of a stable sort is the same whatever the algorithm. What is not the same is
/// which pair is compared first, and that decides the words of a `TypeError`: Python's
/// `sorted([(1, None), (1, 2)])` fails on `2 < None` ("between instances of 'int' and
/// 'NoneType'"), because its first comparison is the second element against the first.
///
/// Below 64 items CPython does exactly this: `count_run` (an ascending or strictly
/// descending run from the start, reversed if descending) and then binary insertion of the
/// rest (`Objects/listobject.c`, `binarysort` and `count_run`, v3.13.5). That is what is
/// ported. At 64 and over CPython merges runs, which is not ported: the order is still the
/// same, and only the words of an error could name the pair the other way round.
public enum PySort {
    public static func sorted<T>(_ items: [T], by lt: (T, T) throws(PyError) -> Bool)
        throws(PyError) -> [T]
    {
        var a = items
        let n = a.count
        if n < 2 { return a }
        let run = try countRun(&a, lt)
        try binarySort(&a, ok: run, lt)
        return a
    }

    static func countRun<T>(_ lo: inout [T], _ lt: (T, T) throws(PyError) -> Bool)
        throws(PyError) -> Int
    {
        let nremaining = lo.count
        var n = 1
        // ascending first
        while n < nremaining {
            if try lt(lo[n], lo[n - 1]) { break }
            n += 1
        }
        if n == nremaining { return n }
        if n > 1 {
            if try lt(lo[0], lo[n - 1]) { return n }
            lo[0..<n].reverse()
        }
        n += 1
        var neq = 0
        func reverseLastNeq(_ lo: inout [T], _ n: Int) {
            if neq > 0 {
                neq += 1
                lo[(n - neq)..<n].reverse()
                neq = 0
            }
        }
        while n < nremaining {
            if try lt(lo[n], lo[n - 1]) {
                reverseLastNeq(&lo, n)
            } else if try lt(lo[n - 1], lo[n]) {
                break
            } else {
                neq += 1
            }
            n += 1
        }
        reverseLastNeq(&lo, n)
        lo[0..<n].reverse()
        while n < nremaining {
            if try lt(lo[n], lo[n - 1]) { break }
            n += 1
        }
        return n
    }

    static func binarySort<T>(_ a: inout [T], ok start: Int,
                              _ lt: (T, T) throws(PyError) -> Bool) throws(PyError)
    {
        var ok = max(start, 1)
        while ok < a.count {
            var l = 0, r = ok
            let pivot = a[ok]
            repeat {
                let m = (l + r) >> 1
                if try lt(pivot, a[m]) { r = m } else { l = m + 1 }
            } while l < r
            a.remove(at: ok)
            a.insert(pivot, at: l)
            ok += 1
        }
    }
}

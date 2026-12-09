import Foundation

/// Comparing place names written by different people in different alphabets
/// (`sources/normalize.py`).
public enum PlaceNames {
    /// `fold`: a place name reduced to something comparable. `Nukuʻalofa` and
    /// `Nukualofa` must match, and so must `Jönköping` and `Jonkoping`: accents are
    /// folded, punctuation and digits dropped, case removed.
    ///
    /// Python decomposes the name (NFKD), keeps what is ASCII, and of that the letters. A
    /// letter with no decomposition is dropped, not transliterated: `Łódź` is `odz`, and
    /// a name in another script is empty.
    ///
    /// Python's tables are Unicode 15.1 and Foundation's may be newer. Unicode never
    /// changes the decomposition of a character it has, so the two differ only on a
    /// character added since, which here decomposes to a letter and there is dropped.
    /// The fixtures hold characters assigned long ago.
    public static func fold(_ name: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in name.decomposedStringWithCompatibilityMapping.unicodeScalars {
            switch scalar.value {
            case 0x61...0x7A: out.append(scalar)
            case 0x41...0x5A: out.append(Unicode.Scalar(scalar.value + 0x20)!)
            default: break
            }
        }
        return String(out)
    }

    /// `components`: a compound name split into the names it may hold. Series objects
    /// are often written as `La Paz/El Alto (BO)` or `Austin/Round Rock (TX)`, and any
    /// part matching the track is evidence. A part of three letters or fewer is dropped:
    /// it collides with too much.
    ///
    /// The name is split before it is folded, at `/`, `(`, `)`, `,`, a hyphen, an en
    /// dash and an em dash, and at nothing that only looks like one of them.
    public static func components(_ name: String) -> [String] {
        var out: [String] = []
        var part = String.UnicodeScalarView()
        func close() {
            let folded = fold(String(part))
            if folded.unicodeScalars.count > 3 { out.append(folded) }
            part = String.UnicodeScalarView()
        }
        for scalar in name.unicodeScalars {
            switch scalar.value {
            case 0x2F, 0x28, 0x29, 0x2C, 0x2D, 0x2013, 0x2014: close()
            default: part.append(scalar)
            }
        }
        close()
        return out
    }
}

import Foundation

/// Search over names: regions, the countries their names begin with, and series objects
/// (docs/swift-rebuild.md, section 11.2, Explore).
///
/// Pure: it is given names and gives back the entries that match, in an order. It reads
/// nothing, knows nothing of what is visited or ticked, and ranks by how the text matches
/// and by nothing else. There is no score in a hit, only the kind of match.
///
/// **Folding.** A name and a query are compared after `fold`: lower case, accents and
/// other marks taken off (`São Tomé` is `sao tome`), a few letters that do not decompose
/// spelled out (`ß` ss, `ø` o, `ł` l, `æ` ae, `đ` d, `þ` th), and everything that is not a
/// letter or a digit read as a space. An apostrophe of any shape joins and separates at
/// once: `Côte d’Ivoire` is found by `divoire`, `d'ivoire` and `ivoire`, and `Nukuʻalofa`
/// by `nukualofa`.
///
/// **Matching.** Every word of the query has to be found in the name, in any order:
/// `Santiago` finds `Santiago de Chile: Plaza de Armas`, and so does `chile santiago`.
/// The kinds of match, best first, are `Match`'s cases. A word that is misspelt by a
/// letter or two is found last (`close`), and only when the better kinds have not filled
/// the list.
public struct SearchIndex: Sendable {
    public enum Kind: Int, Sendable, CaseIterable, Comparable {
        case country, region, object

        public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Target: Sendable, Hashable {
        case region(RegionID)
        /// The words a region's name begins with, before its dash: `Chile` of
        /// `Chile – Santiago`. A way to find regions by the name they share. It is what
        /// the catalogue's names say and not a list of states: NomadMania's own countries
        /// are another read.
        case country(String)
        case object(SeriesItem)

        public var kind: Kind {
            switch self {
            case .country: return .country
            case .region: return .region
            case .object: return .object
            }
        }
    }

    public struct Entry: Sendable, Hashable {
        public let target: Target
        /// As the server spells it. This is what is shown; the folded form is only compared.
        public let name: String
        /// For an object, the name of its series. Shown beside the name, never searched.
        public let context: String?
        /// For a country, the regions whose names begin with it, by id.
        public let regions: [RegionID]

        public init(target: Target, name: String, context: String? = nil, regions: [RegionID] = []) {
            self.target = target
            self.name = name
            self.context = context
            self.regions = regions
        }

        public static func region(_ id: RegionID, _ name: String) -> Entry {
            Entry(target: .region(id), name: name)
        }

        public static func object(_ item: SeriesItem, _ name: String, series: String?) -> Entry {
            Entry(target: .object(item), name: name, context: series)
        }
    }

    /// How a name matched, best first. Not a score: nothing is weighed against anything.
    public enum Match: Int, Sendable, Comparable, CaseIterable {
        /// The whole name is the query.
        case exact
        /// The name begins with the query.
        case prefix
        /// Every word of the query begins a word of the name.
        case words
        /// Every word of the query is inside a word of the name.
        case inside
        /// As `words`, allowing a letter or two wrong in a word of four letters or more.
        case close

        public static func < (a: Match, b: Match) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Hit: Sendable, Hashable {
        public let entry: Entry
        public let match: Match
    }

    public let entries: [Entry]
    /// Each entry's folded name, as bytes, and where its words begin and end in it.
    private let folded: [[UInt8]]
    private let words: [[Range<Int>]]
    /// The extra words an apostrophe makes: the two halves of `d'ivoire`.
    private let halves: [[[UInt8]]]

    public init(_ entries: [Entry]) {
        self.entries = entries
        var folded: [[UInt8]] = []
        var words: [[Range<Int>]] = []
        var halves: [[[UInt8]]] = []
        folded.reserveCapacity(entries.count)
        words.reserveCapacity(entries.count)
        halves.reserveCapacity(entries.count)
        for entry in entries {
            let f = Self.foldParts(entry.name)
            var bytes: [UInt8] = []
            var ranges: [Range<Int>] = []
            for word in f.words {
                if !bytes.isEmpty { bytes.append(0x20) }
                let start = bytes.count
                bytes.append(contentsOf: word.utf8)
                ranges.append(start..<bytes.count)
            }
            folded.append(bytes)
            words.append(ranges)
            halves.append(f.halves.map { Array($0.utf8) })
        }
        self.folded = folded
        self.words = words
        self.halves = halves
    }

    public var count: Int { entries.count }

    // -- folding --------------------------------------------------------------------------

    /// The words of a text as they are compared: see the type's note.
    public static func fold(_ text: String) -> [String] { foldParts(text).words }

    /// `words`, and beside them the halves of every word an apostrophe was taken out of.
    static func foldParts(_ text: String) -> (words: [String], halves: [String]) {
        var words: [String] = []
        var halves: [String] = []
        var word = String.UnicodeScalarView()
        var half = String.UnicodeScalarView()
        var split = false
        func endHalf() {
            if split, !half.isEmpty { halves.append(String(half)) }
            half = String.UnicodeScalarView()
        }
        func endWord() {
            endHalf()
            if !word.isEmpty { words.append(String(word)) }
            word = String.UnicodeScalarView()
            split = false
        }
        // Compatibility decomposition: a letter and its marks come apart, a ligature and
        // a full-width letter become plain ones.
        for scalar in text.lowercased().decomposedStringWithCompatibilityMapping.unicodeScalars {
            if apostrophes.contains(scalar) {
                if !word.isEmpty {
                    if !half.isEmpty { halves.append(String(half)) }
                    half = String.UnicodeScalarView()
                    split = true
                }
                continue
            }
            if let spelled = spelledOut[scalar] {
                word.append(contentsOf: spelled.unicodeScalars)
                half.append(contentsOf: spelled.unicodeScalars)
                continue
            }
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .spacingMark, .enclosingMark:
                continue
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
                 .decimalNumber, .letterNumber, .otherNumber:
                word.append(scalar)
                half.append(scalar)
            default:
                endWord()
            }
        }
        endWord()
        return (words, halves)
    }

    /// Straight, curly and the ones used as letters: the ʻokina of `Nukuʻalofa`.
    static let apostrophes: Set<Unicode.Scalar> = [
        "'", "\u{2019}", "\u{2018}", "\u{02BB}", "\u{02BC}", "\u{02B9}", "\u{0060}", "\u{00B4}",
        "\u{2032}", "\u{A78C}",
    ]

    /// Letters that have no decomposition and are still typed without their stroke.
    static let spelledOut: [Unicode.Scalar: String] = [
        "ß": "ss", "æ": "ae", "œ": "oe", "ø": "o", "đ": "d", "ð": "d", "þ": "th", "ł": "l",
        "ı": "i", "ħ": "h", "ŋ": "n", "ĸ": "k", "ŧ": "t", "ə": "e",
    ]

    // -- searching ------------------------------------------------------------------------

    /// The entries that match, best first, at most `limit` of them. No words in the query,
    /// no hits.
    ///
    /// Within one kind of match the shorter name comes first, then countries before
    /// regions before objects, then the name letter by letter, then the entry's place in
    /// the list it came in: the same query over the same entries gives the same order.
    public func search(_ query: String, limit: Int = 50, kinds: Set<Kind>? = nil) -> [Hit] {
        let tokens = Self.fold(query).map { Array($0.utf8) }
        guard !tokens.isEmpty, limit > 0 else { return [] }
        var whole: [UInt8] = []
        for (i, t) in tokens.enumerated() {
            if i > 0 { whole.append(0x20) }
            whole.append(contentsOf: t)
        }
        var found: [(index: Int, match: Match)] = []
        var missed: [Int] = []
        for i in entries.indices {
            if let kinds, !kinds.contains(entries[i].target.kind) { continue }
            if let match = exactMatch(i, tokens, whole) {
                found.append((i, match))
            } else {
                missed.append(i)
            }
        }
        if found.count < limit {
            for i in missed where closeMatch(i, tokens) { found.append((i, .close)) }
        }
        found.sort { a, b in
            if a.match != b.match { return a.match < b.match }
            let (fa, fb) = (folded[a.index], folded[b.index])
            if fa.count != fb.count { return fa.count < fb.count }
            let (ka, kb) = (entries[a.index].target.kind, entries[b.index].target.kind)
            if ka != kb { return ka < kb }
            if fa != fb { return fa.lexicographicallyPrecedes(fb) }
            return a.index < b.index
        }
        return found.prefix(limit).map { Hit(entry: entries[$0.index], match: $0.match) }
    }

    /// `exact`, `prefix`, `words` or `inside`, or nil.
    private func exactMatch(_ i: Int, _ tokens: [[UInt8]], _ whole: [UInt8]) -> Match? {
        let name = folded[i]
        if name == whole { return .exact }
        if name.starts(with: whole) { return .prefix }
        var best = Match.words
        for token in tokens {
            var begins = false, inside = false
            for range in words[i] {
                let word = name[range]
                if word.starts(with: token) {
                    begins = true
                    break
                }
                if !inside, Self.contains(word, token) { inside = true }
            }
            if !begins {
                for half in halves[i] where half.starts(with: token) {
                    begins = true
                    break
                }
            }
            if begins { continue }
            if inside {
                best = .inside
            } else {
                return nil
            }
        }
        return best
    }

    /// Every token begins a word, give or take a letter or two.
    private func closeMatch(_ i: Int, _ tokens: [[UInt8]]) -> Bool {
        let name = folded[i]
        for token in tokens {
            let allowed = Self.allowed(token.count)
            var ok = false
            for range in words[i] {
                let word = name[range]
                if allowed == 0 ? word.starts(with: token) : Self.near(token, Array(word), allowed) {
                    ok = true
                    break
                }
            }
            if !ok {
                for half in halves[i]
                where allowed == 0 ? half.starts(with: token) : Self.near(token, half, allowed) {
                    ok = true
                    break
                }
            }
            if !ok { return false }
        }
        return true
    }

    /// How many letters of a word may be wrong: none in a short one.
    static func allowed(_ length: Int) -> Int { length < 4 ? 0 : (length < 8 ? 1 : 2) }

    static func contains(_ word: ArraySlice<UInt8>, _ token: [UInt8]) -> Bool {
        guard token.count <= word.count else { return false }
        var start = word.startIndex
        let last = word.endIndex - token.count
        while start <= last {
            if word[start..<(start + token.count)].elementsEqual(token) { return true }
            start += 1
        }
        return false
    }

    /// Whether `token` is within `allowed` edits (a letter put in, left out, changed, or
    /// two neighbours swapped) of the beginning of `word`: a query is often unfinished.
    static func near(_ token: [UInt8], _ word: [UInt8], _ allowed: Int) -> Bool {
        // The first letter is taken to be right. It keeps a typo from matching half the
        // list, and people rarely get it wrong.
        guard let first = token.first, word.first == first else { return false }
        let n = token.count
        guard word.count >= n - allowed else { return false }
        let m = min(word.count, n + allowed)
        var before = [Int](repeating: 0, count: m + 1)   // row i-2
        var above = Array(0...m)                          // row i-1
        var row = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            row[0] = i
            var least = row[0]
            for j in 1...m {
                let cost = token[i - 1] == word[j - 1] ? 0 : 1
                var d = min(above[j] + 1, row[j - 1] + 1, above[j - 1] + cost)
                if i > 1, j > 1, token[i - 1] == word[j - 2], token[i - 2] == word[j - 1] {
                    d = min(d, before[j - 2] + 1)
                }
                row[j] = d
                least = min(least, d)
            }
            if least > allowed { return false }
            (before, above, row) = (above, row, before)
        }
        // The token against any beginning of the word: the least of the last row.
        return above.min()! <= allowed
    }

    // -- countries, from the names of regions ---------------------------------------------

    /// The country entries the names of regions give: the words before the first dash
    /// that stands between spaces (`Chile – Santiago`, `Syria - Southwest (Damascus)`),
    /// as `countries.py` splits them, and the regions that share them.
    ///
    /// A region whose name has no dash and stands alone (`Iceland`) makes no entry of
    /// this kind: the region is found by its own name already.
    public static func countries(fromRegionNames names: [RegionID: String]) -> [Entry] {
        var groups: [String: [RegionID]] = [:]
        var whole: [String: Bool] = [:]
        for (id, name) in names {
            let head = countryPart(of: name)
            guard !head.isEmpty else { continue }
            groups[head, default: []].append(id)
            if head != name { whole[head] = false } else if whole[head] == nil { whole[head] = true }
        }
        var out: [Entry] = []
        for (head, ids) in groups {
            // One region and the name is all of it: nothing to add.
            if ids.count == 1, whole[head] == true { continue }
            out.append(Entry(target: .country(head), name: head,
                             regions: ids.sorted { $0.raw < $1.raw }))
        }
        return out.sorted { $0.name.unicodeScalars.lexicographicallyPrecedes($1.name.unicodeScalars) {
            $0.value < $1.value
        } }
    }

    /// `re.split(r"\s+[–-]\s+", name, maxsplit=1)[0]`
    static func countryPart(of name: String) -> String {
        let scalars = Array(name.unicodeScalars)
        var i = 0
        while i < scalars.count {
            if scalars[i].properties.isWhitespace {
                var j = i
                while j < scalars.count, scalars[j].properties.isWhitespace { j += 1 }
                if j < scalars.count, scalars[j] == "\u{2013}" || scalars[j] == "-",
                   j + 1 < scalars.count, scalars[j + 1].properties.isWhitespace
                {
                    return String(String.UnicodeScalarView(scalars[..<i]))
                }
                i = j
            } else {
                i += 1
            }
        }
        return name
    }
}

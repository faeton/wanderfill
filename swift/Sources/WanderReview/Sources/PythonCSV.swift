import WanderModel

// A CSV file as Python reads one: `open(path, newline="", encoding="utf-8-sig")` and
// `csv.reader` with the default dialect (CPython 3.13.5: `Modules/_io/textio.c`,
// `encodings/utf_8_sig.py` and `Modules/_csv.c`).
//
// A track somebody kept in a spreadsheet for ten years has every one of these in it: a
// byte-order mark, a place with a comma in quotes, a note with a line break in it, lines
// that end in a bare carriage return. A reader that splits at commas and newlines reads
// such a file into other rows than Python does, and then `skipped` says something else.

/// The lines of a text file, each with the ending it had: `\n`, `\r\n` or a lone `\r`.
///
/// The bytes are decoded 8192 at a time, as `TextIOWrapper` does, and only as far as the
/// next line needs. It is not the speed that matters: what is wrong with a file is found
/// in the order Python finds it. A CSV with no `date` column is refused for that, in
/// Python's words, before bytes further on that are not UTF-8 have been looked at.
struct PyTextLines {
    static let pieceSize = 8192
    static let mark: [UInt8] = [0xEF, 0xBB, 0xBF]

    private let bytes: [UInt8]
    private var offset = 0
    /// Bytes of a character cut by the end of a piece, kept for the next.
    private var kept: [UInt8] = []
    /// Whether the start of the file is still to be looked at for a byte-order mark.
    private var atStart = true
    /// A carriage return at the end of a piece, held back until it is known whether a
    /// line feed follows.
    private var heldReturn = false
    private var finished = false
    private var text: [UInt32] = []
    private var used = 0
    private var searched = 0

    init(_ bytes: [UInt8]) { self.bytes = bytes }

    /// The next line, or `nil` at the end. A line cut by the end of the file is given as
    /// it is.
    mutating func next() throws(UTF8DecodeError) -> [UInt32]? {
        while true {
            while searched < text.count {
                let c = text[searched]
                searched += 1
                guard c == 0x0A || c == 0x0D else { continue }
                if c == 0x0D, searched < text.count, text[searched] == 0x0A { searched += 1 }
                return take(to: searched)
            }
            if try !fill() {
                return used < text.count ? take(to: text.count) : nil
            }
        }
    }

    private mutating func take(to end: Int) -> [UInt32] {
        let line = Array(text[used..<end])
        used = end
        searched = end
        if used > 1 << 16 {
            text.removeFirst(used)
            searched -= used
            used = 0
        }
        return line
    }

    /// Decode one more piece. `false` when the file has given all it has.
    private mutating func fill() throws(UTF8DecodeError) -> Bool {
        if finished { return false }
        let piece = bytes[offset..<min(offset + Self.pieceSize, bytes.count)]
        offset += piece.count
        // The read that returns nothing is the one that says the file has ended, and
        // what is cut short is an error only then.
        let final = piece.isEmpty
        var input = kept + piece
        var decoded: [UInt32] = []
        if atStart, input.count < 3, Self.mark.starts(with: input) {
            // Not enough to tell a mark from a character. A file that ends here, on one
            // or two bytes of a mark, reads as empty: Python never comes back to them.
            kept = input
        } else {
            if atStart, input.starts(with: Self.mark) { input.removeFirst(3) }
            atStart = false
            let (codePoints, consumed) = try JSONParser.decodeUTF8(input, final: final)
            decoded = codePoints
            kept = Array(input[consumed...])
        }
        if heldReturn, final || !decoded.isEmpty {
            decoded.insert(0x0D, at: 0)
            heldReturn = false
        }
        if !final, decoded.last == 0x0D {
            decoded.removeLast()
            heldReturn = true
        }
        text.append(contentsOf: decoded)
        if final { finished = true }
        return !(final && decoded.isEmpty)
    }
}

/// `csv.reader(lines)` with the default dialect: a comma between fields, `"` around a
/// field that needs it, `""` for a quote inside one, and nothing else special.
///
/// Not strict, as Python's is not: text after a closing quote is added to the field, a
/// quote in the middle of an unquoted field is a character, and a quote left open takes
/// the rest of the file. A line that is only its ending is a row of no fields.
struct PyCSVReader {
    /// `csv.field_size_limit()`: a field of more characters is `_csv.Error`.
    static let fieldLimit = 131_072

    enum Failure: Error {
        case decode(UTF8DecodeError)
        /// `_csv.Error`, whose `__name__` is `Error`.
        case csv(String)
    }

    private enum State { case startRecord, startField, inField, inQuotedField, quoteInQuotedField, eatCRNL }

    private var lines: PyTextLines
    private var state = State.startRecord
    private var fields: [[UInt32]] = []
    private var field: [UInt32] = []

    init(_ bytes: [UInt8]) { lines = PyTextLines(bytes) }

    /// `Reader_iternext`: the next row, which may run over several lines, or `nil`.
    mutating func next() throws(Failure) -> [[UInt32]]? {
        fields = []
        field = []
        state = .startRecord
        repeat {
            let line: [UInt32]?
            do { line = try lines.next() } catch { throw .decode(error) }
            guard let line else {
                // The end, inside a quoted field or with something in hand: that is the
                // last row. Otherwise there is none.
                if !field.isEmpty || state == .inQuotedField {
                    save()
                    return fields
                }
                return nil
            }
            for c in line { try process(c) }
            try process(nil)
        } while state != .startRecord
        return fields
    }

    private mutating func save() {
        fields.append(field)
        field = []
    }

    private mutating func add(_ c: UInt32) throws(Failure) {
        if field.count >= Self.fieldLimit {
            throw .csv("field larger than field limit (\(Self.fieldLimit))")
        }
        field.append(c)
    }

    /// `parse_process_char`, less what the default dialect never reaches (an escape
    /// character, skipped spaces, strictness). `nil` is the end of a line.
    private mutating func process(_ c: UInt32?) throws(Failure) {
        let newline = c == 0x0A || c == 0x0D
        switch state {
        case .startRecord:
            guard let c else { return }  // an empty line: a row of nothing
            if newline {
                state = .eatCRNL
                return
            }
            state = .startField
            try startField(c)
        case .startField:
            try startField(c)
        case .inField:
            if c == nil || newline {
                save()
                state = c == nil ? .startRecord : .eatCRNL
            } else if c == 0x2C {
                save()
                state = .startField
            } else {
                try add(c!)
            }
        case .inQuotedField:
            guard let c else { return }
            if c == 0x22 {
                state = .quoteInQuotedField
            } else {
                try add(c)
            }
        case .quoteInQuotedField:
            if c == 0x22 {
                try add(0x22)  // `""` is a quote
                state = .inQuotedField
            } else if c == 0x2C {
                save()
                state = .startField
            } else if c == nil || newline {
                save()
                state = c == nil ? .startRecord : .eatCRNL
            } else {
                try add(c!)
                state = .inField
            }
        case .eatCRNL:
            if newline { return }
            if c == nil {
                state = .startRecord
            } else {
                // Not reached: a line from a file ends at its first ending.
                throw .csv("new-line character seen in unquoted field - do you need to open "
                    + "the file with newline=''?")
            }
        }
    }

    private mutating func startField(_ c: UInt32?) throws(Failure) {
        if c == nil || c == 0x0A || c == 0x0D {
            save()
            state = c == nil ? .startRecord : .eatCRNL
        } else if c == 0x22 {
            state = .inQuotedField
        } else if c == 0x2C {
            save()
        } else {
            try add(c!)
            state = .inField
        }
    }
}

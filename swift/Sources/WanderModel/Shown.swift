/// Text as a terminal shows it (`shown` and `one_line` in `plan/model.py`).
///
/// What somebody else wrote (a name from the server, a path, an error) can hold controls
/// and bidirectional overrides: an escape is an instruction to a terminal, and an override
/// makes a line read as another one. They are taken out before anything is printed.
public enum Shown {
    static func isControl(_ v: UInt32) -> Bool {
        (0x00...0x1F).contains(v) || (0x7F...0x9F).contains(v) || v == 0x61C
            || (0x200E...0x200F).contains(v) || (0x202A...0x202E).contains(v)
            || (0x2066...0x2069).contains(v)
    }

    /// `shown(text, fallback)`: the text without those, or `fallback` if nothing is left.
    public static func shown(_ text: String, fallback: String = "") -> String {
        var plain = String.UnicodeScalarView()
        for u in text.unicodeScalars where !isControl(u.value) { plain.append(u) }
        return plain.allSatisfy(\.properties.isWhitespace) ? fallback : String(plain)
    }

    /// `one_line(value)`: `shown` for what somebody wrote. A line break is a space and not
    /// nothing, and so is a tab.
    public static func oneLine(_ text: String) -> String {
        // `str.splitlines`: these end a line, and a carriage return with its line feed is one.
        let breaks: Set<UInt32> = [0x0A, 0x0B, 0x0C, 0x0D, 0x1C, 0x1D, 0x1E, 0x85, 0x2028, 0x2029]
        var lines: [String.UnicodeScalarView] = []
        var line = String.UnicodeScalarView()
        var open = false
        var afterCR = false
        for u in text.unicodeScalars {
            if afterCR, u.value == 0x0A {
                afterCR = false
                continue
            }
            afterCR = false
            if breaks.contains(u.value) {
                lines.append(line)
                line = String.UnicodeScalarView()
                open = false
                afterCR = u.value == 0x0D
            } else {
                line.append(u.value == 0x09 ? " " : u)
                open = true
            }
        }
        if open { lines.append(line) }
        return shown(lines.map { String($0) }.joined(separator: " "))
    }
}

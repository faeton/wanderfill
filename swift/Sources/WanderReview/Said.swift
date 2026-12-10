import WanderModel

/// The owner's replies in a conversation, kept beside the answers taken from them
/// (`said_problem` of `plan/trip_list.py`, which the series answers read too).
public enum Said {
    /// `MAX_SAID`
    public static let maxLength = 2000
    /// `_KEPT_IN_SAID`: in a reply as written, and nowhere else.
    static let kept: Set<UInt32> = [0x0A, 0x0D, 0x09]
    /// `_NOT_IN_WORDS`
    static let notInWords: [ClosedRange<UInt32>] = [
        0x00...0x1F, 0x7F...0x9F, 0x61C...0x61C, 0x200E...0x200F, 0x2028...0x202E,
        0x2066...0x2069, 0xD800...0xDFFF,
    ]

    /// `said_problem(text)`: why this reply cannot be kept, or nil. Nothing is mended: line
    /// breaks and tabs are kept as written.
    public static func problem(_ text: JSONValue) -> String? {
        guard case .string(let s) = text else { return "it is not text" }
        let cps = s.codePointArray
        if cps.count > maxLength { return "too long: \(cps.count) of \(maxLength) characters" }
        if cps.contains(where: { c in !kept.contains(c) && notInWords.contains { $0.contains(c) } }) {
            return "it has a control character in it"
        }
        if !Trips.says(s) { return "there is nothing that can be read in it" }
        return nil
    }
}

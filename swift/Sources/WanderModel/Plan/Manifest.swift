/// `plan/manifest.py`: the one form in which a list is hashed, saved and loaded, and the
/// strict reader every list and answers file goes through.

public enum Manifest {
    /// `json_of(data, path, what)`: a list or answers file, or `PlanInvalid` in Python's
    /// words. Stricter than `json.loads`: a key given twice is refused (json keeps the last,
    /// and the owner may have read the first), and so are `NaN` and the infinities.
    ///
    /// Read on `DeepStack`, so that a deep value it refuses is let go of there. One it reads
    /// comes back as it is: whoever keeps it lets go of it, or walks it, on `DeepStack` too.
    public static func jsonOf(_ data: [UInt8], path: String, what: String)
        throws(PlanLoadError) -> JSONValue
    {
        try DeepStack.run { () throws(PlanLoadError) in
            do {
                return try JSONParser.parse(data, .strict)
            } catch {
                throw .invalid("\(path): not a readable \(what) (\(error))")
            }
        }
    }

    /// `canonical(value)`
    public static func canonical(_ v: JSONValue) throws(JSONEncodeError) -> [UInt8] {
        try JSONWriter.encode(v, .canonical)
    }

    /// `sha256_of(value)`: the hash of a value's canonical JSON.
    public static func sha256Of(_ v: JSONValue) throws(JSONEncodeError) -> String {
        Digest.sha256Hex(try canonical(v))
    }

    /// A stored list's digest, from the file: everything but `sha256` and `created` is the
    /// content (`Stored._stored`).
    public static func storedDigest(_ stored: JSONObject) throws(JSONEncodeError) -> String {
        var content = stored
        content["sha256"] = nil
        content["created"] = nil
        return try sha256Of(.object(content))
    }

    // -- the checks: each says what is wrong, for the caller to say where ------------------

    /// `fields(row, wanted, what, optional)`: an object with every wanted field, and no
    /// field that is neither wanted nor optional.
    public static func fields(_ row: JSONValue, _ wanted: [String], _ what: String,
                              optional: [String] = []) throws(ManifestValueError) -> JSONObject
    {
        guard case .object(let o) = row else {
            throw ManifestValueError("\(what) must be an object, not \(Py.r(row))")
        }
        for name in wanted where o[name] == nil {
            throw ManifestValueError("\(what) has no \(Py.repr(JSONString(name)))")
        }
        for e in o.entries {
            let known = e.key.string.map { wanted.contains($0) || optional.contains($0) } ?? false
            if !known {
                throw ManifestValueError(
                    "\(what) has a field \(Py.r(.string(e.key))), which this version does not know")
            }
        }
        return o
    }

    /// `whole(value, what, low=)`: an int that is not a bool, within what JavaScript counts
    /// exactly, the page reading ids and writing them back.
    public static func whole(_ v: JSONValue, _ what: String, low: Int? = nil)
        throws(ManifestValueError) -> Int
    {
        if case .int(let n) = v, n.magnitude < 1 << 53, low.map({ n >= $0 }) ?? true { return n }
        let least = low.map { " of \($0) or more" } ?? ""
        throw ManifestValueError("\(what) must be a whole number\(least), not \(Py.r(v))")
    }

    /// `number(value, what, low=, high=)`: an int or a float, finite, within the bounds.
    public static func number(_ v: JSONValue, _ what: String, low: Double = 0,
                              high: Double = .infinity) throws(ManifestValueError) -> Double
    {
        let x: Double?
        switch v {
        case .int(let n): x = Double(n)
        case .bigInt(let s): x = Double(s)  // float() of a long, or inf where it overflows
        case .double(let d): x = d
        default: x = nil
        }
        if let x, x.isFinite, low <= x, x <= high { return x + 0.0 }
        throw ManifestValueError(
            "\(what) must be a number from \(Py.g(low)) to \(Py.g(high)), not \(Py.r(v))")
    }

    /// `text(value, what)`: the text, with what UTF-8 cannot hold replaced, as
    /// `encode("utf-16", "surrogatepass").decode("utf-16", "replace")` does: a high and a
    /// low half side by side are the one character they make.
    public static func text(_ v: JSONValue, _ what: String) throws(ManifestValueError) -> String {
        guard case .string(let s) = v else {
            throw ManifestValueError("\(what) must be text, not \(Py.r(v))")
        }
        return mended(s)
    }

    /// The text of `s`, half a surrogate pair replaced as `text` replaces it.
    public static func mended(_ s: JSONString) -> String {
        if case .text(let t) = s { return t }
        let cps = s.codePointArray
        var out = String.UnicodeScalarView()
        var i = 0
        while i < cps.count {
            let c = cps[i]
            if (0xD800...0xDBFF).contains(c), i + 1 < cps.count, (0xDC00...0xDFFF).contains(cps[i + 1]) {
                out.append(Unicode.Scalar(0x10000 + ((c - 0xD800) << 10) + (cps[i + 1] - 0xDC00))!)
                i += 2
                continue
            }
            out.append(Unicode.Scalar(c) ?? "\u{FFFD}")
            i += 1
        }
        return String(out)
    }

    /// `date(value, what)`: a day as `YYYY-MM-DD`, or what is wrong with it.
    public static func date(_ v: JSONValue, _ what: String) throws(ManifestValueError) -> Day {
        switch Validate.parseWhen(v) {
        case .failure(let e): throw ManifestValueError("\(what): \(e.message)")
        case .success(.date(let d)?): return d
        default: throw ManifestValueError("\(what): \(Py.r(v)) is not YYYY-MM-DD")
        }
    }

    // -- the page --------------------------------------------------------------------------

    /// `escape_data(value)`: canonical JSON to put in a script element of a page. The five
    /// characters occur only inside strings of it, so escaping them changes no value.
    public static func escapeData(_ v: JSONValue) throws -> String {
        let bytes = try canonical(v)
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 64)
        func escape(_ cp: String) { out.append(contentsOf: Array("\\u\(cp)".utf8)) }
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            switch b {
            case 0x3C: escape("003c")
            case 0x3E: escape("003e")
            case 0x26: escape("0026")
            case 0xE2 where i + 2 < bytes.count && bytes[i + 1] == 0x80
                && (bytes[i + 2] == 0xA8 || bytes[i + 2] == 0xA9):
                escape(bytes[i + 2] == 0xA8 ? "2028" : "2029")
                i += 2
            default: out.append(b)
            }
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// `fill_page(template, data)`: the page with `data` in it, by `escapeData`. The
    /// template's text has the marker exactly once, or it is another template.
    public static func fillPage(template: String, data: JSONValue) throws -> String {
        let parts = template.split(separator: pageData, omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            throw ManifestValueError(parts.count < 2
                ? "not enough values to unpack (expected 2, got \(parts.count))"
                : "too many values to unpack (expected 2)")
        }
        return String(parts[0]) + (try escapeData(data)) + String(parts[1])
    }

    static let pageData = "__DATA__"

    /// `check_answers_header(raw, body, listed, answers_format=)`: the fields every answers
    /// file has, of whichever list. In the format this reads, for the list's account, and
    /// to the list by its hash.
    public static func checkAnswersHeader(_ raw: JSONValue, body: [String], account: Int,
                                          sha256: String, answersFormat: Int)
        throws(ManifestValueError)
    {
        let o = try fields(raw, ["format", "account", "manifest"] + body, "the answers file",
                           optional: ["via", "said"])
        let format = o["format"]!
        guard case .int(answersFormat) = format else {
            throw ManifestValueError("format \(Py.r(format)) is not \(answersFormat), "
                                     + "the one this reads")
        }
        let given = o["account"]!
        guard case .int(account) = given else {
            throw ManifestValueError("these are answers for account \(Py.r(given)), and the list "
                                     + "is for account \(account)")
        }
        guard Py.eq(o["manifest"]!, .string(JSONString(sha256))) else {
            throw ManifestValueError("these are answers to another list than this one; open the "
                                     + "page that was made with this list, and answer that")
        }
    }

    /// `read_bytes(path, what, limit=)` on bytes already read: over the limit is no such file.
    public static func checkSize(_ data: [UInt8], path: String, what: String, limit: Int)
        throws(PlanLoadError)
    {
        if data.count > limit {
            throw .invalid("\(path): over \(limit / 1_000_000) MB, which is no \(what)")
        }
    }
}

/// A `ValueError` of `plan/manifest.py`'s checks, in Python's words.
public struct ManifestValueError: Error, Equatable, CustomStringConvertible {
    public let message: String

    public init(_ message: String) { self.message = message }

    public var description: String { message }
}

extension WirePlan {
    /// The journal of this plan: `journal-<account>-<fingerprint(basis)[:12]>.ndjson`.
    public var journalName: String {
        "journal-\(Py.str(account))-\(Basis.fingerprint(basis).prefix(12)).ndjson"
    }
}

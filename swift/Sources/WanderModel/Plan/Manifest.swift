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
}

extension WirePlan {
    /// The journal of this plan: `journal-<account>-<fingerprint(basis)[:12]>.ndjson`.
    public var journalName: String {
        "journal-\(Py.str(account))-\(Basis.fingerprint(basis).prefix(12)).ndjson"
    }
}

/// What stops a read, in the kinds `api/errors.py` has for reads.
///
/// One type, so that every read is `throws(ReadError)` and a caller can switch on why. The
/// message is Python's `str(exc)` for the same failure, word for word, where Python has
/// one: the conformance suite compares them.
///
/// A read never ends in "unknown outcome": that is a write's word (WanderWrite). A read
/// that got no answer has changed nothing, and is `transport`.
public struct ReadError: Error, Sendable, Equatable, CustomStringConvertible {
    public enum Kind: String, Sendable, CaseIterable {
        /// `AuthError`: the token is missing, malformed or no longer accepted (401, 403).
        case auth
        /// `ApiError`: the server answered, and the answer was a failure. NomadMania says so
        /// in the body (`"result": "ERROR"`) with HTTP 200.
        case api
        /// `VerificationFailed`: a read that is used as proof was answered without the list
        /// it needs, or with an id that is not a number, or a visit row with a field
        /// missing. Never read as "nothing there" (R8).
        case unproven
        /// `UnreadableAnswer`: the answer is not JSON. A captive portal's page, an empty body.
        case unreadable
        /// `TransportError`: no answer after every attempt, or a redirect, which is never
        /// followed because the request carries the token.
        case transport
        /// The answer is JSON and not of the shape its result type holds. Python raises a
        /// `KeyError` or a `TypeError` of its own there; Swift says which field.
        case malformed
        /// Something on this device: a cache file that cannot be written.
        case local
    }

    public let kind: Kind
    /// The endpoint, as Python names it (`quickEnter/get-visits-to-region`), for `api` and
    /// `unproven`.
    public let action: String?
    public let message: String
    /// The Python exception this is, for the conformance suite and the parity of messages.
    public let pythonType: String

    public init(_ kind: Kind, _ message: String, action: String? = nil, pythonType: String? = nil) {
        self.kind = kind
        self.action = action
        self.message = message
        self.pythonType = pythonType ?? Self.pythonName(kind)
    }

    public var description: String { message }

    /// `ApiError(action, description)`: `str()` of it is `"action: description"`.
    public static func api(_ action: String, _ description: String) -> ReadError {
        ReadError(.api, "\(action): \(description)", action: action)
    }

    /// `VerificationFailed(action, description)`.
    public static func unproven(_ action: String, _ description: String) -> ReadError {
        ReadError(.unproven, "\(action): \(description)", action: action)
    }

    /// A reply that is JSON but not what its type holds.
    public static func malformed(_ action: String, _ what: String) -> ReadError {
        ReadError(.malformed, "\(action): \(what)", action: action)
    }

    static func pythonName(_ kind: Kind) -> String {
        switch kind {
        case .auth: return "AuthError"
        case .api: return "ApiError"
        case .unproven: return "VerificationFailed"
        case .unreadable: return "UnreadableAnswer"
        case .transport: return "TransportError"
        case .malformed: return "MalformedAnswer"
        case .local: return "OSError"
        }
    }
}

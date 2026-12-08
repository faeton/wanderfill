// The NomadMania token, an account, and the hosts a sign-in may use (section 12).
//
// The token is a year-long full-power credential. It is held in a type that prints as
// "Token(redacted)" in every form Swift has for printing a value (description, debug
// description, mirror), so a log line, an assertion message or a `dump` cannot leak it by
// accident. Its text is reached only through `reveal()`, called by the Keychain store and by
// the read client, and nowhere it could be shown.
import Foundation

struct Token: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
              CustomReflectable {
    private let secret: String

    /// A sanity check, not a validation: the server decides. Surrounding whitespace is
    /// trimmed (a paste often carries a newline); anything else that could not be a bearer
    /// token is refused. NomadMania's tokens are UUID-shaped, but the shape is not assumed.
    init?(parsing raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (8...256).contains(text.count),
              text.unicodeScalars.allSatisfy({ Token.allowed.contains($0) })
        else { return nil }
        secret = text
    }

    func reveal() -> String { secret }

    var description: String { "Token(redacted)" }
    var debugDescription: String { "Token(redacted)" }
    var customMirror: Mirror { Mirror(self, children: [:]) }

    private static let allowed = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
}

/// The account a token belongs to, as `whoami` names it. Every plan is bound to `id`.
struct Account: Sendable, Equatable, Codable {
    let id: Int
    let name: String
}

/// Where the sign-in web view may go, and where the token may be read from.
///
/// Measured on 2026-12-08: `https://nomadmania.com/login` answers 301 to `/login/`, which
/// answers 200; the form itself is drawn by the page's script. The list is fixed in the app:
/// a main-frame navigation to any other host is refused, and the sheet offers paste instead.
enum LoginHosts {
    static let start = URL(string: "https://nomadmania.com/login/")!

    /// Hosts the main frame may show. Subframes (the reCAPTCHA, say) are not restricted.
    static let allowed: Set<String> = ["nomadmania.com", "www.nomadmania.com"]

    /// The only origins the token is read from: exactly https, an allowed host, no port.
    static func isTokenOrigin(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.port == nil, url.user == nil,
              let host = url.host(percentEncoded: false)?.lowercased()
        else { return false }
        return allowed.contains(host)
    }

    /// Whether the main frame may load `url`. `about:blank` is allowed; it has no origin
    /// and the token is never read from it.
    static func mainFrameMayLoad(_ url: URL?) -> Bool {
        guard let url else { return false }
        if url.absoluteString == "about:blank" { return true }
        return isTokenOrigin(url)
    }
}

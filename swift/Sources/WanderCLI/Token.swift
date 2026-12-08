import Foundation

/// Where the token comes from: the environment, then `.env` (`find_token` and
/// `read_dotenv` in `cli/common.py`). Nowhere else, and it is never printed, written or
/// put on a command line.
enum Token {
    static let fromEnvironment = "NM_TOKEN in the environment"

    /// The token and where it came from, searched in order of explicitness.
    ///
    /// The environment wins: an exported variable is somebody saying "this one, now", and
    /// a file on disk is not. After that `.env` in the working directory, then in each
    /// directory above it up to the repository's root. The source is returned so that the
    /// command can say which one it used: a token from a file the owner forgot they wrote
    /// is how the wrong account gets written to.
    static func find(environment: [String: String], cwd: String) -> (token: String, source: String) {
        if let env = environment["NM_TOKEN"], !env.isEmpty { return (env, fromEnvironment) }
        var folder = cwd
        while true {
            let candidate = folder == "/" ? "/.env" : folder + "/.env"
            if FileManager.default.fileExists(atPath: candidate) {
                let token = dotenv(at: candidate)["NM_TOKEN"] ?? ""
                if !token.isEmpty { return (token, candidate) }
            }
            // Do not climb out of the repository looking for secrets.
            if FileManager.default.fileExists(atPath: folder == "/" ? "/.git" : folder + "/.git") { break }
            if folder == "/" || folder.isEmpty { break }
            let parent = (folder as NSString).deletingLastPathComponent
            if parent == folder { break }
            folder = parent
        }
        return ("", "")
    }

    /// A `.env` file. Deliberately tiny: `NM_TOKEN=x` and `export NM_TOKEN='x'`, comments
    /// and blank lines. No interpolation, no values over several lines. Never fails: a
    /// file that cannot be read, or is not UTF-8, holds no token.
    static func dotenv(at path: String) -> [String: String] {
        guard let data = FileManager.default.contents(atPath: path),
              let text = String(data: data, encoding: .utf8) else { return [:] }
        return dotenv(text)
    }

    static func dotenv(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            var s = line.trimmingCharacters(in: .whitespaces)
            if s.isEmpty || s.hasPrefix("#") { continue }
            if s.hasPrefix("export ") {
                s = String(s.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            }
            guard let equals = s.firstIndex(of: "=") else { continue }
            var value = s[s.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let first = value.first, first == value.last,
               first == "'" || first == "\""
            {
                value = String(value.dropFirst().dropLast())
            }
            out[s[..<equals].trimmingCharacters(in: .whitespaces)] = value
        }
        return out
    }

    static let missing = """
        No token. Open nomadmania.com while logged in, run
            localStorage.getItem('token')
        in the browser console, and put the value in NM_TOKEN — either
        exported in your shell, or in a .env file next to this repo:
            printf "NM_TOKEN='...'\\n" > .env && chmod 600 .env
        Never paste it into an issue, a gist, or a chat with a model.
        """
}

import Foundation
import Testing
@testable import WanderCLI
@testable import WanderModel

func folder() throws -> String {
    let root = NSTemporaryDirectory() + "wanderfill-cli-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: root + "/repo/inner/deep", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: root + "/repo/.git", withIntermediateDirectories: true)
    return root
}

func write(_ text: String, _ path: String) throws {
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
}

/// The token comes from the environment, then from `.env`, and from nowhere else.
@Test func theEnvironmentWinsOverAFile() throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    try write("NM_TOKEN=from-the-file-0001\n", root + "/repo/.env")
    let found = Token.find(environment: ["NM_TOKEN": "from-the-environment"], cwd: root + "/repo")
    #expect(found.token == "from-the-environment" && found.source == Token.fromEnvironment)
    // An empty variable is not one.
    let file = Token.find(environment: ["NM_TOKEN": ""], cwd: root + "/repo")
    #expect(file.token == "from-the-file-0001" && file.source == root + "/repo/.env")
}

/// From a subdirectory the file above is found, up to the repository's root and no
/// further: nobody climbs out of the repository looking for secrets.
@Test func dotenvIsFoundUpToTheRepositoryRootAndNotAboveIt() throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    try write("NM_TOKEN=outside-the-repository\n", root + "/.env")
    #expect(Token.find(environment: [:], cwd: root + "/repo/inner/deep").token == "")
    try write("export NM_TOKEN='inside-the-repository'\n", root + "/repo/.env")
    let found = Token.find(environment: [:], cwd: root + "/repo/inner/deep")
    #expect(found.token == "inside-the-repository" && found.source == root + "/repo/.env")
    // A nearer file with no token in it does not stop the search.
    try write("OTHER=1\n", root + "/repo/inner/.env")
    #expect(Token.find(environment: [:], cwd: root + "/repo/inner/deep").token == "inside-the-repository")
}

@Test func dotenvIsTinyOnPurpose() {
    let parsed = Token.dotenv("""
        # a comment

        NM_TOKEN = 'quoted value'
        export OTHER="double"
        BARE=plain # not a comment
        no equals sign
        =
        EMPTY=
        """)
    #expect(parsed["NM_TOKEN"] == "quoted value")
    #expect(parsed["OTHER"] == "double")
    #expect(parsed["BARE"] == "plain # not a comment", "no parser with features")
    #expect(parsed["EMPTY"] == "" && parsed["no equals sign"] == nil)
    #expect(Token.dotenv(at: "/nonexistent/.env") == [:], "a file that cannot be read holds no token")
}

/// No token: Python's words, on stderr, and status 1. The token is asked for by the name
/// of the variable and never by anything it could be confused with.
@Test func withoutATokenNothingIsAskedOfTheServer() async throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    for command in ["whoami", "export", "state"] {
        let console = CapturedConsole()
        let status = await CLI.run([command], console: console, environment: [:], cwd: root + "/repo")
        #expect(status == 1 && console.stdout == "")
        #expect(console.stderr.hasPrefix("No token. Open nomadmania.com while logged in, run\n"))
        #expect(console.stderr.contains("Never paste it into an issue, a gist, or a chat with a model."))
    }
}

/// A token that is too short to be one is refused before any request, and which file it
/// came from is said: its path, never the token.
@Test func theSourceOfTheTokenIsSaidAndTheTokenIsNot() async throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    try write("NM_TOKEN=short\n", root + "/repo/.env")
    let console = CapturedConsole()
    let status = await CLI.run(["whoami"], console: console, environment: [:], cwd: root + "/repo/inner")
    #expect(status == 2 && console.stdout == "")
    #expect(console.stderr == "token from \(root)/repo/.env\nerror: no usable token; set NM_TOKEN\n")
    #expect(!console.stderr.contains("short\n") || console.stderr.hasSuffix("NM_TOKEN\n"))

    let fromEnvironment = CapturedConsole()
    _ = await CLI.run(["whoami"], console: fromEnvironment, environment: ["NM_TOKEN": "short"], cwd: root)
    #expect(fromEnvironment.stderr == "error: no usable token; set NM_TOKEN\n", "no line for the environment")
}

@Test func usageIsAnErrorOfStatusTwoAndHelpIsAnAnswer() async {
    for argv in [["nonsense"], [], ["export", "--series", "1"], ["state", "--series", "x"]] {
        let console = CapturedConsole()
        #expect(await CLI.run(argv, console: console, environment: [:], cwd: "/") == 2, "\(argv)")
        #expect(console.stdout == "" && !console.stderr.isEmpty)
    }
    for argv in [["--help"], ["export", "--help"], ["help", "state"], ["--version"]] {
        let console = CapturedConsole()
        #expect(await CLI.run(argv, console: console, environment: [:], cwd: "/") == 0, "\(argv)")
        #expect(console.stderr == "" && !console.stdout.isEmpty)
    }
    let version = CapturedConsole()
    _ = await CLI.run(["--version"], console: version, environment: [:], cwd: "/")
    #expect(version.stdout == "wanderfill 0.1.0-swift\n")
}

/// `shown` and `one_line`: what a server or a file wrote is printed without the characters
/// that are instructions to a terminal.
@Test func controlsAreTakenOutOfWhatIsPrinted() {
    #expect(Shown.oneLine("no\u{1B}[2J\u{202E} such\ttoken") == "no[2J such token")
    #expect(Shown.oneLine("two\r\nlines\nand\u{2028}more") == "two lines and more")
    #expect(Shown.shown(" \u{200E} ", fallback: "?") == "?")
    #expect(Account.normalised("./a//b/./c/") == "a/b/c" && Account.normalised("/x/") == "/x")
    #expect(Account.grouped(1234567) == "1,234,567" && Account.grouped(999) == "999")
}

/// R7, `test_only_reporting_commands_get_a_cache`: plan, apply, check, state, export and
/// the undo commands must see the server. A drift check or a deletion read-back against a
/// cached answer would pass for the wrong reason.
///
/// In Swift the types say most of it: `Reads` has no cache in it, and what plans or checks
/// takes `Reads`. What is left is who may make the cached kind, and that is asserted on
/// the source of every module, as Python's test asserts it on `cli/`: a new use has to be
/// argued for here. A walk that found nothing has read nothing, and must not pass.
@Test func onlyReportingCommandsGetACache() throws {
    /// The files that may make a cache or a cached client: the three reporting commands,
    /// when they arrive. Today nothing makes one.
    let allowed: Set<String> = [
        "WanderCLI/History.swift", "WanderCLI/Evidence.swift", "WanderCLI/Share.swift",
    ]
    let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
    var read = 0, uses: [String] = [], plain = 0, defined = 0
    let walker = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
    while let file = walker?.nextObject() as? URL {
        guard file.pathExtension == "swift" else { continue }
        read += 1
        let text = try String(contentsOf: file, encoding: .utf8)
        let name = file.path.replacingOccurrences(of: sources.path + "/", with: "")
        // Code, not prose: a comment may name them.
        let code = text.split(separator: "\n").filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }.joined(separator: "\n")
        if code.contains("CachedReads(") || code.contains("ReadCache(") { uses.append(name) }
        if code.contains("final class ReadCache") || code.contains("struct CachedReads") { defined += 1 }
        if code.contains("client.reads") || code.contains("Reads(transport:") { plain += 1 }
    }
    #expect(read > 30, "\(read) source files read")
    #expect(plain >= 2, "the commands that read live were found: \(plain)")
    #expect(Set(uses).subtracting(allowed).isEmpty, "a cache is made in \(uses)")
    #expect(defined == 1, "the cache's own file was among those read")
}

@Test func aDotenvThatIsNotTextHoldsNoToken() throws {
    let root = try folder()
    defer { try? FileManager.default.removeItem(atPath: root) }
    try Data([0xFF, 0xFE] + Array(" not utf-8 at all".utf8)).write(to: URL(fileURLWithPath: root + "/.env"))
    #expect(Token.dotenv(at: root + "/.env") == [:])
}

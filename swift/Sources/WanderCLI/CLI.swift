import ArgumentParser
import Foundation
import WanderModel
import WanderRead

/// The `wanderfill` command, as the Python one is (docs/swift-rebuild.md, section 1): the
/// same commands, flags, exit statuses (0, 1, 2, 3, 130) and the same two outputs. The
/// commands arrive phase by phase; this is phase 2: `whoami`, `export`, `state`. None of
/// them writes to the profile, and nothing here can: this target reaches no write yet.
///
/// ArgumentParser reads the arguments and nothing else. What is printed and which status
/// a run ends with are decided here, so that they stay Python's.
struct Wanderfill: ParsableCommand {
    static let version = "0.1.0-swift"

    static let configuration = CommandConfiguration(
        commandName: "wanderfill",
        abstract: "Import your location history into NomadMania. Unofficial, unaffiliated.",
        discussion: "Token comes from NM_TOKEN, or from a .env file here or above. This is "
            + "the Swift port, in progress: whoami, export and state. Every other command "
            + "is still the Python package's.",
        version: "wanderfill \(version)",
        subcommands: [Whoami.self, Export.self, State.self])

    struct Whoami: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "check the token and show the account")
    }

    struct Export: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "read-only dump of the profile")

        @Option(help: "write here instead of stdout") var out: String?
        @Flag(help: "include every visit record (slow)") var full = false
    }

    struct State: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "read-only: KYE, series and YES as the server has them")

        @Option(help: "one series id, e.g. 1 for World Capitals") var series: Int?
    }
}

enum CLI {
    /// One run: the arguments in, the exit status out.
    ///
    /// 0 done; 1 no token; 2 an error that ended the run, and a command line that cannot
    /// be read (as argparse); 130 interrupted.
    static func run(_ arguments: [String], console: Console, environment: [String: String],
                    cwd: String) async -> Int32
    {
        let command: ParsableCommand
        do {
            command = try Wanderfill.parseAsRoot(arguments)
        } catch {
            // `--help` and `--version` are answers; anything else is a usage error.
            if Wanderfill.exitCode(for: error) == .success {
                console.out(Wanderfill.message(for: error))
                return 0
            }
            console.err(Wanderfill.fullMessage(for: error))
            return 2
        }
        if command is Wanderfill {
            // No command at all: argparse calls that an error.
            console.err(Wanderfill.helpMessage())
            return 2
        }
        guard command is Wanderfill.Whoami || command is Wanderfill.Export
            || command is Wanderfill.State
        else {
            // ArgumentParser's own: `help`, and `--help` on a command.
            do {
                var own = command
                try own.run()
                return 0
            } catch {
                if Wanderfill.exitCode(for: error) == .success {
                    console.out(Wanderfill.message(for: error))
                    return 0
                }
                console.err(Wanderfill.fullMessage(for: error))
                return 2
            }
        }

        let (token, source) = Token.find(environment: environment, cwd: cwd)
        guard !token.isEmpty else {
            console.err(Token.missing)
            return 1
        }
        // Said, because a token from a file the owner forgot they wrote is how the wrong
        // account gets written to. Its path, never the token.
        if source != Token.fromEnvironment { console.err("token from \(Shown.oneLine(source))") }
        let client: LiveReadClient
        do {
            client = try LiveReadClient(token: token)
        } catch {
            printError(error, console)
            return 2
        }
        var reads = client.reads
        reads.progress = Progress(console, client.traffic).show
        let status: Int32
        do {
            status = try await run(command, reads, console)
        } catch {
            printError(error, console)
            status = 2
        }
        // What the run cost on the wire. Printed on failure too: on a slow link "how far
        // did it get" matters.
        if client.traffic.requests > 0 { console.err(client.traffic.summary()) }
        return status
    }

    /// One of the account commands against reads that are already made.
    static func run(_ command: ParsableCommand, _ reads: Reads, _ console: Console)
        async throws(ReadError) -> Int32
    {
        if command is Wanderfill.Whoami { return try await Account.whoami(reads, console) }
        if let export = command as? Wanderfill.Export {
            return try await Account.export(reads, console, out: export.out, full: export.full)
        }
        if let state = command as? Wanderfill.State {
            return try await Account.state(reads, console, series: state.series)
        }
        return 2
    }

    /// `error: ...`, each line of it without controls: an error can quote what a server
    /// or a file said.
    static func printError(_ error: ReadError, _ console: Console) {
        let lines = error.message.split(separator: "\n", omittingEmptySubsequences: false)
        console.err("error: " + lines.map { Shown.oneLine(String($0)) }.joined(separator: "\n"))
    }
}

/// `progress(label, done, total)` that speaks every two seconds, and once at the end.
final class Progress: @unchecked Sendable {
    private let console: Console
    private let traffic: Traffic
    private let lock = NSLock()
    private let started = ContinuousClock.now
    private var last: ContinuousClock.Instant?

    init(_ console: Console, _ traffic: Traffic) {
        self.console = console
        self.traffic = traffic
    }

    func show(_ label: String, _ done: Int, _ total: Int) {
        let now = ContinuousClock.now
        let due: Bool = lock.withLock {
            if done < total, let last, now - last < .seconds(2) { return false }
            last = now
            return true
        }
        guard due else { return }
        let kb = Int((Double(traffic.wireBytes) / 1024).rounded(.toNearestOrEven))
        let seconds = Int((now - started).components.seconds)
        console.err("  \(label) \(done)/\(total) · \(Account.grouped(kb)) KB · \(seconds)s")
    }
}

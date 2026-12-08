import Foundation
import Testing
@testable import WanderCLI
@testable import WanderModel
@testable import WanderRead

/// `whoami`, `export` and `state` as the Python command line runs them (section 7.3 of
/// docs/swift-rebuild.md: executable fixtures). Each fixture is one run of `cli.main` in
/// the Python suite: its arguments, what its client was answered, and then stdout, stderr,
/// the exit status and the file it wrote. Swift has to ask for the same and print the same.
///
/// What a person reads is compared word for word here, since nothing in it is decoration.
/// A usage error is compared by its status alone: its words are argparse's.
@Test func accountCommands() async throws {
    var m = Mismatches("cli")
    var commands = Set<String>()
    for row in try rows("cli") {
        let out = obj(row["out"])
        let root = scratch()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let argv = array(obj(row["in"])["argv"]).compactMap(text)
        let shown = argv.joined(separator: " ")
        commands.insert(argv.first ?? "")
        let console = CapturedConsole()
        let transport = ScriptedTransport(trace: array(out["trace"]), lang: "en")
        var status: Int32
        do {
            let command = try Wanderfill.parseAsRoot(argv.map { $0.replacingOccurrences(of: "{out}", with: root) })
            do {
                status = try await CLI.run(command, Reads(transport: transport, clock: fixedClock), console)
            } catch {
                CLI.printError(error, console)
                status = 2
            }
        } catch {
            // A command line that cannot be read: 2, as argparse.
            m.check(out["status"] == .int(2) && array(out["trace"]).isEmpty,
                    "\(shown): refused, python \(Py.r(out["status"] ?? .null))")
            continue
        }
        if out["raised"] != .null {
            // Python fell over a reply with a traceback. Swift ends with an error.
            m.check(status == 2, "\(shown): status \(status), where Python raised")
            continue
        }
        m.check(.int(Int(status)) == out["status"], "\(shown): status \(status), python "
                + Py.r(out["status"] ?? .null))
        let stdout = console.stdout.replacingOccurrences(of: root, with: "{out}")
        let stderr = console.stderr.replacingOccurrences(of: root, with: "{out}")
        m.check(stdout == text(out["stdout"]), "\(shown) stdout:\n\(stdout)\npython:\n\(text(out["stdout"]) ?? "")")
        m.check(stderr == text(out["stderr"]), "\(shown) stderr:\n\(stderr)\npython:\n\(text(out["stderr"]) ?? "")")
        m.check(transport.problems.isEmpty, "\(shown): \(transport.problems.joined(separator: "; "))")
        let files = obj(out["files"])
        let mine = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted()
        m.check(mine == files.entries.map { Py.text($0.key) }.sorted(), "\(shown): files \(mine)")
        for e in files.entries {
            let written = FileManager.default.contents(atPath: root + "/" + Py.text(e.key)).map { [UInt8]($0) }
            m.check(written == b64(e.value), "\(shown): \(Py.text(e.key)) differs:\n"
                    + String(decoding: written ?? [], as: UTF8.self))
        }
    }
    m.report()
    #expect(commands == ["whoami", "export", "state"])
}

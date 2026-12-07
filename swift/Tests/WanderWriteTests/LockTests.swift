import Foundation
import Testing
@testable import WanderWrite

/// The `flock` spike of phase 0 (docs/swift-rebuild.md, section 8.3): a lock held by
/// Python's `account_lock` makes Swift refuse, and the reverse, with Python's own words.
///
/// The Python side is the real `wanderfill.plan.apply.account_lock`, run from the package's
/// venv (`WANDERFILL_PYTHON`, or `.venv/bin/python` at the repository root). Without one,
/// the interop tests are skipped and say so.

let repoRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent()

let python: String? = {
    if let p = ProcessInfo.processInfo.environment["WANDERFILL_PYTHON"] { return p }
    let p = repoRoot.appendingPathComponent(".venv/bin/python").path
    return FileManager.default.isExecutableFile(atPath: p) ? p : nil
}()

let pyLock = """
import sys
from pathlib import Path
from wanderfill.api.errors import DriftError
from wanderfill.plan.apply import account_lock
mode, account, dirs = sys.argv[1], int(sys.argv[2]), [Path(d) for d in sys.argv[3:]]
try:
    with account_lock(dirs, account):
        print("held", flush=True)
        if mode == "hold":
            sys.stdin.read()
except DriftError as exc:
    print("refused:" + str(exc), flush=True)
"""

func tempDir() throws -> String {
    let d = FileManager.default.temporaryDirectory
        .appendingPathComponent("wf-lock-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d.path
}

/// Python holding the lock until its stdin closes.
final class PythonHolder {
    let process = Process()
    let stdin = Pipe()
    let stdout = Pipe()

    init(account: Int, dirs: [String]) throws {
        process.executableURL = URL(fileURLWithPath: python!)
        process.arguments = ["-c", pyLock, "hold", String(account)] + dirs
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        let line = readLine(stdout.fileHandleForReading)
        precondition(line == "held", "python did not take the lock: \(line)")
    }

    func release() {
        try? stdin.fileHandleForWriting.close()
        process.waitUntilExit()
    }
}

func readLine(_ h: FileHandle) -> String {
    var bytes: [UInt8] = []
    while let d = try? h.read(upToCount: 1), let b = d.first, b != 0x0A { bytes.append(b) }
    return String(decoding: bytes, as: UTF8.self)
}

/// What Python says when it tries once: "held", or "refused:<message>".
func pythonTries(account: Int, dirs: [String]) throws -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: python!)
    p.arguments = ["-c", pyLock, "try", String(account)] + dirs
    let out = Pipe()
    p.standardOutput = out
    try p.run()
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    return text.trimmingCharacters(in: .newlines)
}

@Suite(.serialized, .enabled(if: python != nil, "no wanderfill venv: set WANDERFILL_PYTHON"))
struct PythonInterop {
    @Test func pythonHoldsSwiftRefusesWithPythonsWords() throws {
        let dir = try tempDir()
        let holder = try PythonHolder(account: 42, dirs: [dir])
        defer { holder.release() }
        // What a second Python run says, so the words are compared, not assumed.
        let pyWords = try pythonTries(account: 42, dirs: [dir])
        #expect(throws: LockError.busy(account: 42, path: dir + "/.lock-42")) {
            _ = try AccountLock.acquire(dirs: [dir], account: 42)
        }
        do {
            _ = try AccountLock.acquire(dirs: [dir], account: 42)
        } catch {
            #expect("refused:" + error.description == pyWords)
        }
        // Another account is not held.
        let other = try AccountLock.acquire(dirs: [dir], account: 43)
        #expect(other.paths == [dir + "/.lock-43"])
    }

    @Test func swiftHoldsPythonRefuses() throws {
        let dir = try tempDir()
        var lock: AccountLock? = try AccountLock.acquire(dirs: [dir], account: 7)
        #expect(lock?.paths == [dir + "/.lock-7"])
        let said = try pythonTries(account: 7, dirs: [dir])
        #expect(said == "refused:another run is writing to account 7 (it holds \(dir)/.lock-7). "
                + "Wait for it to finish; nothing was sent.")
        lock = nil  // released with the descriptor
        #expect(try pythonTries(account: 7, dirs: [dir]) == "held")
        #expect(FileManager.default.fileExists(atPath: dir + "/.lock-7"), "the file stays")
    }

    @Test func oneSharedDirectoryIsEnough() throws {
        // Two runs with different work directories meet where they share one.
        let shared = try tempDir(), mine = try tempDir(), theirs = try tempDir()
        let holder = try PythonHolder(account: 5, dirs: [theirs, shared])
        defer { holder.release() }
        #expect(throws: LockError.busy(account: 5, path: shared + "/.lock-5")) {
            _ = try AccountLock.acquire(dirs: [mine, shared].sorted(), account: 5)
        }
    }
}

@Test func twoLocksInOneProcessExcludeEachOther() throws {
    let dir = try tempDir()
    let first = try AccountLock.acquire(dirs: [dir], account: 1)
    #expect(throws: LockError.busy(account: 1, path: dir + "/.lock-1")) {
        _ = try AccountLock.acquire(dirs: [dir], account: 1)
    }
    _ = first
}

@Test func missingDirectoriesAreSkippedAndNeverCreated() throws {
    let dir = try tempDir()
    let missing = dir + "/not-here"
    let lock = try AccountLock.acquire(dirs: [missing, dir, dir + "/./"], account: 9)
    #expect(lock.paths == [dir + "/.lock-9"], "one directory, however it is spelled")
    #expect(!FileManager.default.fileExists(atPath: missing))
}

@Test func pathsSortByPartsNotByString() {
    // "/a/b" < "/a-c" by parts ("a" < "a-c"), the other way round as strings ("/" > "-").
    let parts = AccountLock.pathParts
    #expect(parts("/a/b").lexicographicallyPrecedes(parts("/a-c")))
    #expect("/a-c" < "/a/b")
}

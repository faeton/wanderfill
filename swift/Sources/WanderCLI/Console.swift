import Foundation

/// Where a command's two kinds of output go. They are separate contracts: stdout is the
/// answer, stderr is what the run said on the way (docs/swift-rebuild.md, section 1).
protocol Console: Sendable {
    func out(_ line: String)
    func err(_ line: String)
}

struct StandardConsole: Console {
    func out(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
    func err(_ line: String) { FileHandle.standardError.write(Data((line + "\n").utf8)) }
}

/// Keeps what was printed, for a test to read.
final class CapturedConsole: Console, @unchecked Sendable {
    private let lock = NSLock()
    private var outLines: [String] = []
    private var errLines: [String] = []

    func out(_ line: String) { lock.withLock { outLines.append(line) } }
    func err(_ line: String) { lock.withLock { errLines.append(line) } }

    var stdout: String { lock.withLock { outLines.map { $0 + "\n" }.joined() } }
    var stderr: String { lock.withLock { errLines.map { $0 + "\n" }.joined() } }
}

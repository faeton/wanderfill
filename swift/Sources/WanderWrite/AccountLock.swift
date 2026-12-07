#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The right to write to one account, or a refusal at once (`plan/apply.py` `account_lock`).
///
/// The same system call as Python's, `flock(LOCK_EX | LOCK_NB)`, on `.lock-<account>` in
/// every given directory that exists, so a Python run and a Swift run exclude each other.
/// Never `fcntl` record locks: those do not see a `flock` lock on Linux, and on macOS they
/// are dropped when any descriptor of the file is closed.
///
/// The lock lives as long as this object, which keeps the descriptors open; it dies with
/// the process, so a crash never leaves one behind. The lock files stay, because removing
/// one would let a third run lock a different file of the same name. Directories that do
/// not exist are not created, so two runs whose work directories differ meet only where
/// they share an existing directory. A busy lock is a refusal, never a wait.
///
/// Not `Sendable`: it belongs to the one `WriteCoordinator` that holds it from the
/// snapshot to the end of read-back (docs/swift-rebuild.md, section 5.7).
public final class AccountLock {
    public let paths: [String]
    private var fds: [Int32]

    private init(paths: [String], fds: [Int32]) {
        self.paths = paths
        self.fds = fds
    }

    deinit {
        for fd in fds { close(fd) }
    }

    public static func acquire(dirs: [String], account: Int) throws(LockError) -> AccountLock {
        var paths: [String] = []
        var fds: [Int32] = []
        func release() { for fd in fds { close(fd) } }
        for dir in try distinct(dirs) {
            let path = dir.hasSuffix("/") ? dir + ".lock-\(account)" : dir + "/.lock-\(account)"
            // Python's open("ab"): create if missing, 0666 less the umask.
            let fd = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o666)
            if fd < 0 {
                let e = errno
                release()
                throw .unusable(path: path, what: "locked", reason: strerrorText(e))
            }
            fds.append(fd)
            if flock(fd, LOCK_EX | LOCK_NB) != 0 {
                let e = errno
                release()
                if e == EWOULDBLOCK || e == EAGAIN { throw .busy(account: account, path: path) }
                throw .unusable(path: path, what: "locked", reason: strerrorText(e))
            }
            paths.append(path)
        }
        return AccountLock(paths: paths, fds: fds)
    }

    /// `_distinct`: the directories that exist, each once however it was spelled (by device
    /// and inode, the first spelling kept), sorted by resolved path as Python sorts `Path`s.
    static func distinct(_ dirs: [String]) throws(LockError) -> [String] {
        var seen: [String: String] = [:]  // "dev:ino" -> first spelling
        var order: [String] = []
        for d in dirs {
            var st = stat()
            if stat(d, &st) != 0 {
                let e = errno
                if e == ENOENT { continue }
                throw .unusable(path: d, what: "read", reason: strerrorText(e))
            }
            let id = "\(st.st_dev):\(st.st_ino)"
            if seen[id] == nil {
                seen[id] = d
                order.append(id)
            }
        }
        let found = order.map { seen[$0]! }
        return found.sorted { pathParts(resolved($0)).lexicographicallyPrecedes(pathParts(resolved($1))) {
            $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) { $0.value < $1.value }
        } }
    }

    static func resolved(_ p: String) -> String {
        guard let r = realpath(p, nil) else { return p }
        defer { free(r) }
        return String(cString: r)
    }

    /// `PurePosixPath.parts`: the root, then each name. Python orders paths by these, not by
    /// the string: `/a/b` comes before `/a-c`.
    static func pathParts(_ p: String) -> [String] {
        let names = p.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return p.hasPrefix("/") ? ["/"] + names : names
    }
}

func strerrorText(_ e: Int32) -> String {
    String(cString: strerror(e))
}

/// Python raises `DriftError` with these words; the CLI prints them as they are.
public enum LockError: Error, Equatable, CustomStringConvertible {
    case busy(account: Int, path: String)
    case unusable(path: String, what: String, reason: String)

    public var description: String {
        switch self {
        case let .busy(account, path):
            return "another run is writing to account \(account) (it holds \(path)). "
                + "Wait for it to finish; nothing was sent."
        case let .unusable(path, what, reason):
            return "\(path) cannot be \(what) (\(reason)), so whether another write of this "
                + "account is open or under way is unknown; nothing more is sent."
        }
    }
}

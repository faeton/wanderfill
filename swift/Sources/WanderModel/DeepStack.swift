import Foundation

/// Runs work that may go deep on a thread with room for it.
///
/// A file somebody hands us can nest a value thousands of levels deep, and Python reads
/// one nearly ten thousand deep. Reading such a value here takes no stack, but letting go
/// of it does: Swift frees a nested value by calling itself once for each level, and a
/// thread that is not the main one has half a megabyte on a Mac or a phone, which three
/// thousand levels overran (found by the macOS tests on 2026-12-09, as a bus error). So
/// what reads an untrusted file does it in here: the value is made, used and let go of
/// on this thread, and only what was worked out of it, which is flat, comes back.
///
/// The caller waits. It is for work that would have kept its thread busy anyway.
package enum DeepStack {
    /// Sixteen megabytes: some sixty thousand levels, six times what Python's reader allows.
    package static let size = 16 << 20

    package static func run<T: Sendable, E: Error>(
        _ body: @escaping @Sendable () throws(E) -> T
    ) throws(E) -> T {
        let box = DeepStackBox<T, E>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            do throws(E) {
                box.result = .success(try body())
            } catch {
                box.result = .failure(error)
            }
            done.signal()
        }
        thread.stackSize = size
        thread.start()
        done.wait()
        return try box.result!.get()
    }
}

/// What the other thread hands back. Written once before the semaphore is signalled and
/// read once after it.
private final class DeepStackBox<T, E: Error>: @unchecked Sendable {
    var result: Result<T, E>?
}

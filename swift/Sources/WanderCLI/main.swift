import Foundation

// Ctrl-C: these commands only read, so stopping at once loses nothing. Python prints
// "interrupted" and ends with 130.
signal(SIGINT, SIG_IGN)
let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
interrupt.setEventHandler {
    FileHandle.standardError.write(Data("\ninterrupted\n".utf8))
    exit(130)
}
interrupt.resume()

exit(await CLI.run(Array(CommandLine.arguments.dropFirst()), console: StandardConsole(),
                   environment: ProcessInfo.processInfo.environment,
                   cwd: FileManager.default.currentDirectoryPath))

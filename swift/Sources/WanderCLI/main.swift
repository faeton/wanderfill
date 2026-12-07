import ArgumentParser

/// The `wanderfill` command. Only `--version` exists so far; the commands arrive phase by
/// phase (docs/swift-rebuild.md, section 13), with the Python CLI's names, flags and exit
/// codes.
struct Wanderfill: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "wanderfill",
        abstract: "Unofficial NomadMania client (Swift port, in progress).",
        version: "0.0.0-swift")
}

Wanderfill.main()

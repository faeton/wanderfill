// swift-tools-version: 6.0
//
// The Swift core and CLI of wanderfill. Builds on macOS and Linux; nothing here imports an
// Apple-only framework (docs/swift-rebuild.md, R3). The one system library beside zlib is
// SQLite, for WanderPhotosLibrary, imported only where the SDK has a `SQLite3` module. The module graph is the authority graph
// of section 4.2: the planner cannot reach a write, the executor cannot reach the review
// code, and only the CLI links the undo coordinators. `Tools/check-graph.py` asserts it.
//
// Every dependency is listed in section 4.3 with its reason, pinned exactly (R13).

import PackageDescription

let strict: [SwiftSetting] = [.swiftLanguageMode(.v6)]

let package = Package(
    name: "Wanderfill",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        // Read: what every app and the CLI link.
        .library(name: "WanderReadKit",
                 targets: ["WanderModel", "WanderGeo", "WanderReview", "WanderRead", "WanderPlan"]),
        // Write: the iPhone app from phase 4, the Mac app, the CLI.
        .library(name: "WanderWriteKit", targets: ["WanderWrite"]),
        // Undo: the CLI only.
        .library(name: "WanderUndoKit", targets: ["WanderUndo"]),
        .executable(name: "wanderfill", targets: ["WanderCLI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "5.1.2"),
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.41.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
    ],
    targets: [
        .systemLibrary(name: "CZlib", path: "Sources/CZlib"),

        .target(name: "WanderModel",
                dependencies: ["CZlib", .product(name: "Crypto", package: "swift-crypto")],
                swiftSettings: strict),
        .target(name: "WanderGeo",
                dependencies: ["WanderModel",
                               .product(name: "SwiftProtobuf", package: "swift-protobuf")],
                // The source of MVT/vector_tile.pb.swift, kept beside it.
                exclude: ["MVT/vector_tile.proto"],
                swiftSettings: strict),
        .target(name: "WanderReview", dependencies: ["WanderModel", "WanderGeo"],
                swiftSettings: strict),
        // As `api/` in Python, which imports nothing from `geo/` or `plan/`: so the write
        // path, which depends on Read, cannot reach Geo or Review through it.
        .target(name: "WanderRead", dependencies: ["WanderModel"], swiftSettings: strict),
        .target(name: "WanderPlan", dependencies: ["WanderModel", "WanderRead", "WanderReview"],
                swiftSettings: strict),
        // The Mac's Photos database (`sources/photos_app.py`), read with the system's SQLite:
        // the `SQLite3` module of the macOS SDK, which is no dependency of ours (section 4.3).
        // Where there is no such module (Linux) it builds and holds only a reader that
        // answers nil. Not in a product: the CLI links it, and the Mac app may later.
        .target(name: "WanderPhotosLibrary", dependencies: ["WanderModel", "WanderReview"],
                swiftSettings: strict),
        // Not Geo, Review or Plan: the executor computes nothing (R2).
        .target(name: "WanderWrite", dependencies: ["WanderModel", "WanderRead"],
                swiftSettings: strict),
        .target(name: "WanderUndo", dependencies: ["WanderModel", "WanderRead", "WanderWrite"],
                swiftSettings: strict),
        .executableTarget(name: "WanderCLI",
                          // Geo for `series-objects`, which reads the public tiles.
                          dependencies: ["WanderModel", "WanderGeo", "WanderRead", "WanderReview",
                                         "WanderPlan", "WanderWrite", "WanderUndo", "WanderPhotosLibrary",
                                         .product(name: "ArgumentParser",
                                                  package: "swift-argument-parser")],
                          swiftSettings: strict),

        .testTarget(name: "WanderModelTests", dependencies: ["WanderModel"],
                    swiftSettings: strict),
        // SwiftProtobuf to draw the tiles a harvest is tested on.
        .testTarget(name: "WanderGeoTests",
                    dependencies: ["WanderGeo",
                                   .product(name: "SwiftProtobuf", package: "swift-protobuf")],
                    swiftSettings: strict),
        .testTarget(name: "WanderReadTests", dependencies: ["WanderRead"],
                    swiftSettings: strict),
        // Every fixture the Python suite recorded (tests/conformance.py), run in Swift.
        .testTarget(name: "ConformanceTests",
                    dependencies: ["WanderModel", "WanderRead", "WanderGeo", "WanderReview",
                                   "WanderPhotosLibrary", "WanderCLI"],
                    swiftSettings: strict),
        .testTarget(name: "WanderReviewTests", dependencies: ["WanderReview"],
                    swiftSettings: strict),
        .testTarget(name: "WanderPhotosLibraryTests",
                    dependencies: ["WanderPhotosLibrary", "WanderReview", "WanderModel"],
                    swiftSettings: strict),
        .testTarget(name: "WanderWriteTests", dependencies: ["WanderWrite"],
                    swiftSettings: strict),
        .testTarget(name: "WanderCLITests",
                    dependencies: ["WanderCLI", "WanderRead", "WanderModel", "WanderGeo", "WanderReview"],
                    swiftSettings: strict),
    ]
)

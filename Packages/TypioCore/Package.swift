// swift-tools-version: 6.2

import PackageDescription

/// TypioCore holds Typio's UI-independent logic: the expansion engine and
/// shortcut matcher, shortcut validation, search, snippet variables and
/// import/export formats.
/// Nothing in here imports SwiftUI or AppKit, so it can be tested in isolation
/// with `swift test`.
let package = Package(
    name: "TypioCore",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "TypioCore", targets: ["TypioCore"]),
    ],
    targets: [
        .target(name: "TypioCore"),
        .testTarget(name: "TypioCoreTests", dependencies: ["TypioCore"]),
    ]
)

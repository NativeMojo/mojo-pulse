// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MojoPulse",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")
    ],
    targets: [
        // What AI tools on this Mac are doing. No UI and no network calls of
        // its own beyond name lookups, so it can be tested alone.
        .target(name: "AIModel", path: "Sources/AIModel", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(
            name: "MojoPulse",
            dependencies: [
                "AIModel",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/MojoPulse",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("IOBluetooth"),
                // Let the relocated executable find Sparkle.framework once the
                // Makefile embeds it in MojoPulse.app/Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        // Pure-logic tests only (`swift test`). `swift build` and the Makefile
        // never build this target, so releases don't depend on it.
        .testTarget(
            name: "MojoPulseTests",
            dependencies: ["MojoPulse"],
            path: "Tests/MojoPulseTests"
        ),
        .testTarget(name: "AIModelTests", dependencies: ["AIModel"], path: "Tests/AIModelTests")
    ]
)

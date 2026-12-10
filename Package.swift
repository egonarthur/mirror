// swift-tools-version:6.0
import PackageDescription

// Swift Testing ships with the Command Line Tools but outside the default search path.
// scripts/test.sh passes the framework paths explicitly.
let package = Package(
    name: "Mirror",
    defaultLocalization: "pt-BR",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Mirror", targets: ["Mirror"]),
        .library(name: "MirrorCore", targets: ["MirrorCore"]),
    ],
    targets: [
        .target(
            name: "MirrorCore",
            path: "sources/mirror-core",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "Mirror",
            dependencies: ["MirrorCore"],
            path: "sources/mirror",
            exclude: ["resources/Info.plist"]
        ),
        .testTarget(
            name: "MirrorCoreTests",
            dependencies: ["MirrorCore"],
            path: "tests/mirror-core-tests"
        ),
    ]
)

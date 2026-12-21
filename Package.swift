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
        .target(name: "MirrorPresentation", dependencies: ["MirrorCore"], path: "sources/mirror-presentation"),
        .executableTarget(
            name: "Mirror",
            dependencies: ["MirrorCore", "MirrorPresentation"],
            path: "sources/mirror",
            exclude: ["resources/Info.plist"],
            resources: [.copy("resources/AppIcon.png")]
        ),
        .testTarget(name: "MirrorPresentationTests", dependencies: ["MirrorPresentation", "MirrorCore"], path: "tests/mirror-presentation-tests"),
        .testTarget(
            name: "MirrorCoreTests",
            dependencies: ["MirrorCore"],
            path: "tests/mirror-core-tests"
        ),
    ]
)

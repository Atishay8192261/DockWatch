// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let rustLibDir = "\(packageRoot)/target/aarch64-apple-darwin/release"

let package = Package(
    name: "DockWatch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DockWatchCore", targets: ["DockWatchCore"]),
        .executable(name: "DockWatch", targets: ["DockWatchApp"])
    ],
    targets: [
        .target(
            name: "CRustDockWatch",
            path: "Sources/CRustDockWatch",
            publicHeadersPath: "include"
        ),
        .target(
            name: "DockWatchCore",
            dependencies: ["CRustDockWatch"],
            path: "Sources/DockWatchCore",
            linkerSettings: [
                .unsafeFlags(["-L", rustLibDir, "-ldockwatch_core"]),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("IOKit"),
                .linkedFramework("OpenDirectory"),
                .linkedLibrary("proc")
            ]
        ),
        .executableTarget(
            name: "DockWatchApp",
            dependencies: ["DockWatchCore"],
            path: "Sources/DockWatchApp"
        ),
        .testTarget(
            name: "DockWatchCoreTests",
            dependencies: ["DockWatchCore"],
            path: "Tests/DockWatchCoreTests"
        )
    ]
)

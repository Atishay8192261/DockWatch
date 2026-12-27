// swift-tools-version: 6.0
import PackageDescription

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
            name: "CDockWatchSys",
            path: "Sources/CDockWatchSys",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("proc")
            ]
        ),
        .target(
            name: "DockWatchCore",
            dependencies: ["CDockWatchSys"],
            path: "Sources/DockWatchCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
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

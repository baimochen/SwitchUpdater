// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SwitchUpdater",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SwitchUpdaterCore",
            targets: ["SwitchUpdaterCore"]
        ),
        .executable(
            name: "SwitchUpdater",
            targets: ["SwitchUpdaterApp"]
        ),
        .executable(
            name: "switch-helper-mcp",
            targets: ["SwitchHelperMCP"]
        )
    ],
    targets: [
        .target(
            name: "SwitchUpdaterCore",
            path: "Sources/SwitchUpdaterCore"
        ),
        .executableTarget(
            name: "SwitchUpdaterApp",
            dependencies: ["SwitchUpdaterCore"],
            path: "Sources/SwitchUpdaterApp"
        ),
        .executableTarget(
            name: "SwitchHelperMCP",
            dependencies: ["SwitchUpdaterCore"],
            path: "Sources/SwitchHelperMCP"
        ),
        .testTarget(
            name: "SwitchUpdaterTests",
            dependencies: ["SwitchUpdaterCore"],
            path: "Tests/SwitchUpdaterTests"
        )
    ]
)

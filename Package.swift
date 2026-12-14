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
        .testTarget(
            name: "SwitchUpdaterTests",
            dependencies: ["SwitchUpdaterCore"],
            path: "Tests/SwitchUpdaterTests"
        )
    ]
)

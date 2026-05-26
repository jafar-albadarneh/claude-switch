// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClaudeSwitch",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ClaudeSwitch", targets: ["ClaudeSwitch"]),
        .executable(name: "claude-switch", targets: ["claude-switch"]),
        .library(name: "ClaudeSwitchCore", targets: ["ClaudeSwitchCore"]),
    ],
    targets: [
        .target(
            name: "ClaudeSwitchCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "ClaudeSwitch",
            dependencies: ["ClaudeSwitchCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "claude-switch",
            dependencies: ["ClaudeSwitchCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "ClaudeSwitchCoreTests",
            dependencies: ["ClaudeSwitchCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

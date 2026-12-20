// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LaunchPad",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "LaunchPad", targets: ["LaunchPad"]),
        .executable(name: "LaunchGridRecovery", targets: ["LaunchGridRecovery"])
    ],
    targets: [
        .target(name: "LaunchCore"),
        .target(name: "ShortcutSupport"),
        .executableTarget(name: "LaunchGridRecovery", dependencies: ["ShortcutSupport"]),
        .executableTarget(name: "LaunchPad", dependencies: ["LaunchCore", "ShortcutSupport"]),
        .testTarget(name: "LaunchCoreTests", dependencies: ["LaunchCore"]),
        .testTarget(name: "LaunchPadTests", dependencies: ["LaunchPad", "LaunchCore", "ShortcutSupport"])
    ]
)

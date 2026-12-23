// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Devox",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DevoxCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "Devox", dependencies: ["DevoxCore"]),
        .testTarget(name: "DevoxTests", dependencies: ["Devox", "DevoxCore"]),
        .testTarget(name: "DevoxCoreTests", dependencies: ["DevoxCore"]),
    ],
    swiftLanguageModes: [.v5]
)

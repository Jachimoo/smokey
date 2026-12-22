// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "smokey",
    defaultLocalization: "pl",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Napisy", targets: ["Napisy"]),
        .executable(name: "napisy-cli", targets: ["napisy-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.2.0"),
    ],
    targets: [
        .target(name: "NapisyCore", dependencies: [.product(name: "WhisperKit", package: "WhisperKit")]),
        .executableTarget(name: "Napisy", dependencies: ["NapisyCore"]),
        .executableTarget(name: "napisy-cli", dependencies: ["NapisyCore"]),
        .testTarget(name: "NapisyCoreTests", dependencies: ["NapisyCore"]),
    ]
)

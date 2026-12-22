// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "smokey",
    defaultLocalization: "pl",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "smokey", targets: ["smokey"]),
        .executable(name: "smokey-cli", targets: ["smokey-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.2.0"),
    ],
    targets: [
        .target(name: "SmokeyCore", dependencies: [.product(name: "WhisperKit", package: "WhisperKit")]),
        .executableTarget(name: "smokey", dependencies: ["SmokeyCore"]),
        .executableTarget(name: "smokey-cli", dependencies: ["SmokeyCore"]),
        .testTarget(name: "SmokeyCoreTests", dependencies: ["SmokeyCore"]),
        .testTarget(name: "SmokeyAppTests", dependencies: ["smokey", "SmokeyCore"]),
    ]
)

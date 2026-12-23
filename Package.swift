// swift-tools-version: 6.3
import PackageDescription

let package = Package(
    name: "Ridgebar",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "Ridgebar"),
        .testTarget(name: "RidgebarTests", dependencies: ["Ridgebar"])
    ]
)

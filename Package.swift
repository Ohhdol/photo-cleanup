// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PhotoCleanup",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "AILink"),
        .target(name: "PhotoCore"),
        .executableTarget(name: "CleanApp", dependencies: ["AILink", "PhotoCore"]),
        .testTarget(name: "AILinkTests", dependencies: ["AILink"]),
        .testTarget(name: "PhotoCoreTests", dependencies: ["PhotoCore"]),
        .testTarget(name: "CleanAppTests", dependencies: ["CleanApp"]),
    ]
)

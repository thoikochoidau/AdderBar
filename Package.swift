// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AdderBar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AdderCore"),
        .executableTarget(name: "AdderBar", dependencies: ["AdderCore"]),
        .testTarget(name: "AdderCoreTests", dependencies: ["AdderCore"]),
    ],
    swiftLanguageModes: [.v5]
)

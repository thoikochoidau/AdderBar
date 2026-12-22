// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DeathAdderRevival",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AdderCore"),
        .executableTarget(name: "DeathAdderRevival", dependencies: ["AdderCore"]),
        .testTarget(name: "AdderCoreTests", dependencies: ["AdderCore"]),
    ],
    swiftLanguageModes: [.v5]
)

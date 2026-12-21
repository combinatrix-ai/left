// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "left",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LeftCore", targets: ["LeftCore"]),
        .executable(name: "left", targets: ["left"]),
    ],
    targets: [
        .target(name: "LeftCore"),
        .executableTarget(name: "left", dependencies: ["LeftCore"]),
        .testTarget(name: "LeftCoreTests", dependencies: ["LeftCore"], resources: [.copy("Fixtures")]),
    ]
)

// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QreataKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EditModel", targets: ["EditModel"]),
        .library(name: "Recorder", targets: ["Recorder"]),
        .executable(name: "qreata-smoke", targets: ["qreata-smoke"])
    ],
    targets: [
        .target(name: "EditModel"),
        .target(name: "Recorder", dependencies: ["EditModel"]),
        .executableTarget(name: "qreata-smoke", dependencies: ["Recorder", "EditModel"]),
        .testTarget(name: "EditModelTests", dependencies: ["EditModel"]),
        .testTarget(name: "RecorderTests", dependencies: ["Recorder", "EditModel"])
    ]
)

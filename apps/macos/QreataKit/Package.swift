// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QreataKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EditModel", targets: ["EditModel"]),
        .library(name: "Recorder", targets: ["Recorder"]),
        .library(name: "RenderEngine", targets: ["RenderEngine"]),
        .executable(name: "qreata-smoke", targets: ["qreata-smoke"]),
        .executable(name: "QreataApp", targets: ["QreataApp"])
    ],
    targets: [
        .target(name: "EditModel"),
        .target(name: "Recorder", dependencies: ["EditModel"]),
        .target(name: "RenderEngine", dependencies: ["EditModel"]),
        .executableTarget(name: "qreata-smoke", dependencies: ["Recorder", "EditModel", "RenderEngine"]),
        .executableTarget(name: "QreataApp", dependencies: ["EditModel", "Recorder", "RenderEngine"]),
        .testTarget(name: "EditModelTests", dependencies: ["EditModel"]),
        .testTarget(name: "RecorderTests", dependencies: ["Recorder", "EditModel"]),
        .testTarget(name: "RenderEngineTests", dependencies: ["RenderEngine", "EditModel"]),
        .testTarget(name: "QreataAppTests", dependencies: ["QreataApp"])
    ]
)

// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QreataKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EditModel", targets: ["EditModel"])
    ],
    targets: [
        .target(name: "EditModel"),
        .testTarget(name: "EditModelTests", dependencies: ["EditModel"])
    ]
)

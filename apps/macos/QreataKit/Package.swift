// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QreataKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EditModel", targets: ["EditModel"]),
        .library(name: "Recorder", targets: ["Recorder"]),
        .library(name: "RenderEngine", targets: ["RenderEngine"]),
        .library(name: "Transcription", targets: ["Transcription"]),
        .library(name: "Licensing", targets: ["Licensing"]),
        .library(name: "CloudUpload", targets: ["CloudUpload"]),
        .executable(name: "qreata-smoke", targets: ["qreata-smoke"]),
        .executable(name: "QreataApp", targets: ["QreataApp"]),
        .executable(name: "qreata-license", targets: ["qreata-license"])
    ],
    dependencies: [
        // Pure-compute on-device Whisper (CoreML), no TCC/usage-description prompt —
        // unlike `Speech`/`SFSpeechRecognizer`, which hard-crashes any process lacking
        // an `NSSpeechRecognitionUsageDescription` (see `transcription-report.md`).
        // Pinned to an exact version per the transcription task's SPM-dependency rule.
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.1.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.9.2")
    ],
    targets: [
        .target(name: "EditModel"),
        .target(name: "MediaEffects", dependencies: ["EditModel"]),
        .target(name: "Recorder", dependencies: ["EditModel", "Transcription", "MediaEffects"]),
        .target(name: "RenderEngine", dependencies: ["EditModel", "Transcription", "MediaEffects"]),
        .target(name: "Transcription", dependencies: [
            "EditModel",
            .product(name: "WhisperKit", package: "WhisperKit")
        ]),
        .executableTarget(name: "qreata-smoke", dependencies: ["Recorder", "EditModel", "RenderEngine", "Transcription",
                                                                .product(name: "WhisperKit", package: "WhisperKit")],
                          exclude: ["Info.plist"],
                          linkerSettings: [
                              .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                                            "-Xlinker", "__info_plist",
                                            "-Xlinker", "Sources/qreata-smoke/Info.plist"])
                          ]),
        .target(name: "Licensing"),
        .target(name: "CloudUpload"),
        .executableTarget(name: "QreataApp", dependencies: [
            "EditModel", "Recorder", "RenderEngine", "Transcription", "Licensing", "CloudUpload", "MediaEffects",
            .product(name: "Sparkle", package: "Sparkle")
        ], resources: [.process("Resources")],
           linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "qreata-license", dependencies: ["Licensing"]),
        .testTarget(name: "MediaEffectsTests", dependencies: ["MediaEffects", "EditModel"]),
        .testTarget(name: "EditModelTests", dependencies: ["EditModel"]),
        .testTarget(name: "RecorderTests", dependencies: ["Recorder", "EditModel"]),
        .testTarget(name: "RenderEngineTests", dependencies: ["RenderEngine", "EditModel"]),
        .testTarget(name: "TranscriptionTests", dependencies: ["Transcription", "EditModel"]),
        .testTarget(name: "LicensingTests", dependencies: ["Licensing"]),
        .testTarget(name: "CloudUploadTests", dependencies: ["CloudUpload"]),
        .testTarget(name: "QreataAppTests", dependencies: ["QreataApp", "CloudUpload"])
    ]
)

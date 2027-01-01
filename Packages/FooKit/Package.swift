// swift-tools-version: 6.2
import PackageDescription

/// UI-facing targets run on the main actor unless they say otherwise.
let mainActor: [SwiftSetting] = [.defaultIsolation(MainActor.self)]
let strings: [Resource] = [.process("Resources")]

let package = Package(
    name: "FooKit",
    defaultLocalization: "en",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FooProtocol", targets: ["FooProtocol"]),
        .library(name: "FooCLIKit", targets: ["FooCLIKit"]),
        .library(name: "FooCore", targets: ["FooCore"]),
        .library(name: "FooUI", targets: ["FooUI"]),
        .library(name: "CaptureEngine", targets: ["CaptureEngine"]),
        .library(name: "CaptureUI", targets: ["CaptureUI"]),
        .library(name: "Annotation", targets: ["Annotation"]),
        .library(name: "ScreenshotTool", targets: ["ScreenshotTool"]),
        .library(name: "RecordingTool", targets: ["RecordingTool"]),
        .library(name: "PreviewTool", targets: ["PreviewTool"]),
        .library(name: "SpeechTool", targets: ["SpeechTool"]),
        .library(name: "Launcher", targets: ["Launcher"]),
        .library(name: "RemoteUI", targets: ["RemoteUI"]),
        .library(name: "Bun", targets: ["Bun"]),
        .library(name: "Plugins", targets: ["Plugins"]),
        .library(name: "AITool", targets: ["AITool"]),
        .library(name: "Updates", targets: ["Updates"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        // Shared by the app and the command line tool. No AppKit.
        .target(name: "FooProtocol"),
        .target(
            name: "FooCLIKit",
            dependencies: ["FooProtocol", .product(name: "ArgumentParser", package: "swift-argument-parser")],
        ),

        // Pure engines. No user interface.
        .target(name: "ImageStitching"),
        .target(name: "CaptureEngine", dependencies: ["FooProtocol"]),

        // Updates of the app itself.
        .target(
            name: "Updates",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            swiftSettings: mainActor,
        ),

        // User interface and tools.
        .target(name: "FooCore", dependencies: ["FooProtocol"], resources: strings, swiftSettings: mainActor),
        .target(name: "FooUI", dependencies: ["FooCore"], resources: strings, swiftSettings: mainActor),
        .target(
            name: "CaptureUI",
            dependencies: ["FooCore", "FooUI", "CaptureEngine"],
            resources: strings,
            swiftSettings: mainActor,
        ),
        .target(
            name: "Annotation",
            dependencies: ["FooCore", "FooUI", "CaptureEngine"],
            resources: strings,
            swiftSettings: mainActor,
        ),
        .target(
            name: "ScreenshotTool",
            dependencies: ["FooCore", "FooUI", "CaptureEngine", "CaptureUI", "ImageStitching", "Annotation"],
            resources: strings,
            swiftSettings: mainActor,
        ),
        .target(
            name: "RecordingTool",
            dependencies: ["FooCore", "FooUI", "CaptureEngine", "CaptureUI"],
            resources: strings,
            swiftSettings: mainActor,
        ),
        .target(
            name: "PreviewTool",
            dependencies: ["FooCore", "FooUI", "CaptureEngine"],
            resources: strings,
            swiftSettings: mainActor,
        ),
        .target(name: "SpeechTool", dependencies: ["FooCore", "FooUI"], resources: strings, swiftSettings: mainActor),
        .target(name: "Launcher", dependencies: ["FooCore", "FooUI"], resources: strings, swiftSettings: mainActor),
        .target(name: "RemoteUI", dependencies: ["FooCore", "FooUI"], resources: strings, swiftSettings: mainActor),
        // Runs the programs of the two below.
        .target(name: "Bun", dependencies: ["FooCore", "FooUI"], resources: strings, swiftSettings: mainActor),
        .target(
            name: "AITool",
            dependencies: ["FooCore", "FooUI", "Bun"],
            resources: strings,
            swiftSettings: mainActor,
        ),
        .target(
            name: "Plugins",
            dependencies: ["FooCore", "FooUI", "Bun"],
            resources: strings,
            swiftSettings: mainActor,
        ),

        .testTarget(name: "FooProtocolTests", dependencies: ["FooProtocol", "FooCLIKit"]),
        .testTarget(name: "ImageStitchingTests", dependencies: ["ImageStitching"]),
        .testTarget(name: "CaptureEngineTests", dependencies: ["CaptureEngine"]),
        .testTarget(
            name: "ToolTests",
            dependencies: [
                "FooCore",
                "FooCLIKit",
                "FooUI",
                "CaptureUI",
                "Annotation",
                "ScreenshotTool",
                "RecordingTool",
                "PreviewTool",
                "SpeechTool",
                "Launcher",
                "RemoteUI",
                "Bun",
                "Plugins",
                "AITool",
            ],
            swiftSettings: mainActor,
        ),
    ],
)

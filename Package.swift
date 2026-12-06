// swift-tools-version: 6.2
// bakupu Meeting（会議の録音・文字起こし・助言）。bakupu HQ のリポから Meeting に要る部分だけを切り出したもの。
// 設計は docs/decisions/ の会議の文書を参照。

import PackageDescription

let tca: Target.Dependency = .product(
    name: "ComposableArchitecture",
    package: "swift-composable-architecture"
)

let dependencies: Target.Dependency = .product(name: "Dependencies", package: "swift-dependencies")
let dependenciesMacros: Target.Dependency = .product(name: "DependenciesMacros", package: "swift-dependencies")

let package = Package(
    name: "BakupuMeeting",
    defaultLocalization: "ja",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "BakupuMeeting", targets: ["BakupuMeeting"]),
        .executable(name: "meeting-mcp", targets: ["meeting-mcp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-composable-architecture", exact: "1.26.2"),
        .package(url: "https://github.com/apple/swift-collections", exact: "1.7.3"),
        .package(url: "https://github.com/pointfreeco/swift-dependencies", exact: "1.17.1"),
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.2", traits: ["Diarizer"]),
        .package(url: "https://github.com/argmaxinc/WhisperKit", exact: "1.1.1"),
    ],
    targets: [
        .target(name: "AppLogging"),
        .target(name: "ClaudeCLIDomain"),
        .target(name: "ClaudeCLIKit", dependencies: ["ClaudeCLIDomain"]),
        .target(name: "TranscriptDomain"),
        .target(name: "MCPKit"),
        .target(
            name: "TranscriptEngine",
            dependencies: [
                "AppLogging", "TranscriptDomain",
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "WhisperKit", package: "WhisperKit"),
            ]
        ),
        .target(name: "MeetingDomain", dependencies: ["TranscriptDomain"]),
        .target(
            name: "MeetingEngine",
            dependencies: ["ClaudeCLIKit", "ClaudeCLIDomain", "AppLogging", "MeetingDomain", "OnDeviceSpeech", "TranscriptDomain", "TranscriptEngine"]
        ),
        .target(name: "MeetingClient", dependencies: ["MeetingDomain", "TranscriptDomain", dependencies, dependenciesMacros]),
        .target(name: "MeetingClientLive", dependencies: ["MeetingClient", "MeetingDomain", "MeetingEngine"]),
        .target(name: "DesignSystem"),
        .target(name: "OnDeviceSpeech"),
        .target(
            name: "MeetingFeature",
            dependencies: ["AppLogging", "MeetingDomain", "MeetingClient", "DesignSystem", "TranscriptDomain", tca],
            resources: [.process("Resources")]
        ),
        .target(name: "MeetingMCP", dependencies: ["MCPKit", "MeetingDomain", "TranscriptDomain"]),
        .executableTarget(name: "BakupuMeeting", dependencies: ["AppLogging", "DesignSystem", "MeetingClient", "MeetingClientLive", "MeetingDomain", "MeetingFeature", "MeetingMCP", tca]),
        .executableTarget(name: "meeting-mcp", dependencies: ["MCPKit", "MeetingDomain", "MeetingEngine", "MeetingMCP"]),
        .testTarget(name: "ClaudeCLIKitTests", dependencies: ["ClaudeCLIKit", "ClaudeCLIDomain"], resources: [.copy("Fixtures")]),
        .testTarget(name: "MeetingDomainTests", dependencies: ["MeetingDomain", "TranscriptDomain"]),
        .testTarget(name: "TranscriptDomainTests", dependencies: ["TranscriptDomain"]),
        .testTarget(name: "TranscriptEngineTests", dependencies: ["TranscriptDomain", "TranscriptEngine"]),
        .testTarget(name: "MeetingEngineTests", dependencies: ["ClaudeCLIKit", "MeetingEngine", "MeetingDomain", "OnDeviceSpeech", "TranscriptDomain", "TranscriptEngine"]),
        .testTarget(name: "OnDeviceSpeechTests", dependencies: ["OnDeviceSpeech"]),
        .testTarget(name: "MeetingClientLiveTests", dependencies: ["MeetingClientLive", "MeetingClient", "MeetingDomain", "MeetingEngine", "TranscriptDomain"]),
        .testTarget(name: "MeetingFeatureTests", dependencies: ["DesignSystem", "MeetingFeature", "MeetingClient", "MeetingDomain", "TranscriptDomain", tca]),
        .testTarget(name: "MCPKitTests", dependencies: ["MCPKit"]),
        .testTarget(name: "MeetingMCPTests", dependencies: ["MCPKit", "MeetingDomain", "MeetingMCP", "TranscriptDomain"]),
    ],
    swiftLanguageModes: [.v6]
)

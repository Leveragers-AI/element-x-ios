// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AgentVoice",
    defaultLocalization: "fr",
    platforms: [.iOS("18.5")],
    products: [
        .library(name: "AgentVoiceCore", targets: ["AgentVoiceCore"]),
        .library(name: "AgentVoiceUI", targets: ["AgentVoiceUI"]),
        .library(name: "AgentVoiceActivity", targets: ["AgentVoiceActivity"])
    ],
    targets: [
        .target(name: "AgentVoiceCore",
                resources: [.copy("Resources/smart_turn.mlmodelc"), .copy("Resources/smart_turn-LICENSE.txt")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "AgentVoiceActivity",
                resources: [.process("Resources")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "AgentVoiceUI",
                dependencies: ["AgentVoiceCore", "AgentVoiceActivity"],
                resources: [.process("Shaders")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AgentVoiceUITests",
                    dependencies: ["AgentVoiceUI", "AgentVoiceCore", "AgentVoiceActivity"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AgentVoiceCoreTests",
                    dependencies: ["AgentVoiceCore"],
                    swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)

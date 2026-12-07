// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Earl",
    platforms: [.macOS(.v26)],
    dependencies: [
        // R2-2: speaker diarization on the Neural Engine. Pinned exactly; only the
        // Diarizer trait, so its text normalization and TTS aren't linked.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.5", traits: ["Diarizer"]),
        // D-4: automatic updates from a signed feed. 2.10 is too new to trust.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6"),
    ],
    targets: [
        // E-1: dependencies point down only. Earl (the app) → the adapters
        // (EarlWhisper, EarlFluid, EarlLLM) → EarlStages and EarlAudio →
        // EarlCore. Adapters never import each other, and nothing below Earl
        // touches SwiftUI, AppKit, Prefs or global state (tools/check-layers.sh).
        .target(name: "EarlCore", path: "Sources/EarlCore"),
        .target(name: "EarlAudio", dependencies: ["EarlCore"], path: "Sources/EarlAudio"),
        .target(name: "EarlStages", dependencies: ["EarlCore", "EarlAudio"], path: "Sources/EarlStages"),
        .target(name: "EarlWhisper", dependencies: ["EarlStages"], path: "Sources/EarlWhisper"),
        .target(name: "EarlFluid", dependencies: ["EarlStages", .product(name: "FluidAudio", package: "FluidAudio")],
                path: "Sources/EarlFluid"),
        .target(name: "EarlLLM", dependencies: ["EarlStages"], path: "Sources/EarlLLM"),
        .executableTarget(name: "Earl", dependencies: ["EarlCore", "EarlAudio", "EarlStages", "EarlWhisper", "EarlFluid", "EarlLLM",
                                                       .product(name: "FluidAudio", package: "FluidAudio"),
                                                       .product(name: "Sparkle", package: "Sparkle")],
                          path: "Sources/Earl",
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        // E-1: synthetic meetings and their scoring, for the tests and the bench.
        .target(name: "EarlTestKit", dependencies: ["EarlCore", "EarlAudio", "EarlStages"], path: "Sources/EarlTestKit"),
        // E-1: the bench (tools/lab.sh): engines side by side on the same meetings.
        .executableTarget(name: "earl-lab", dependencies: ["EarlTestKit", "EarlCore", "EarlAudio", "EarlStages", "EarlWhisper",
                                                           "EarlFluid", "EarlLLM", .product(name: "FluidAudio", package: "FluidAudio")],
                          path: "Sources/EarlLab"),
        .testTarget(name: "EarlFluidTests", dependencies: ["EarlFluid"], path: "Tests/EarlFluidTests"),
        .testTarget(name: "EarlLabTests", dependencies: ["earl-lab"], path: "Tests/EarlLabTests"),
        .testTarget(name: "EarlStagesTests", dependencies: ["EarlStages"], path: "Tests/EarlStagesTests"),
        .testTarget(name: "EarlWhisperTests", dependencies: ["EarlWhisper"], path: "Tests/EarlWhisperTests"),
        .testTarget(name: "EarlLLMTests", dependencies: ["EarlLLM"], path: "Tests/EarlLLMTests"),
        .testTarget(name: "EarlAudioTests", dependencies: ["EarlAudio"], path: "Tests/EarlAudioTests"),
        .testTarget(name: "EarlCoreTests", dependencies: ["EarlCore"], path: "Tests/EarlCoreTests"),
        .testTarget(name: "EarlTests", dependencies: ["Earl", "EarlTestKit"], path: "Tests/EarlTests",
                    resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v5]
)

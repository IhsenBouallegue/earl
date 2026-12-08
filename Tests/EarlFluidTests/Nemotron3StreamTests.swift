import Foundation
import Testing
@testable import EarlFluid

/// The Nemotron 3 diarization model for the live-speakers bench, without loading it.
struct Nemotron3StreamTests {
    @Test func modelIsInstalledOnlyWithBundleAndSilenceEmbedding() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earl-nemotron3-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try #require(LiveSpeakerModel3(in: root))
        #expect(model.config.latencySeconds < 1.1)
        #expect(model.modelURL.path.hasSuffix("/monolithic/v2/Nemotron3Diarizer_low.mlmodelc"))
        #expect(!model.isInstalled)
        try FileManager.default.createDirectory(at: model.modelURL, withIntermediateDirectories: true)
        try Data().write(to: model.modelURL.appendingPathComponent("coremldata.bin"))
        #expect(!model.isInstalled)
        try Data(count: 512 * 4).write(to: model.silenceURL)
        #expect(model.isInstalled)
    }

    @Test func unknownAndSplitPresetsAreRefused() {
        let root = FileManager.default.temporaryDirectory
        #expect(LiveSpeakerModel3(in: root, preset: "nope") == nil)
        #expect(LiveSpeakerModel3(in: root, preset: "fast32-split") == nil)
        #expect(LiveSpeakerModel3(in: root, preset: "fast") != nil)
    }
}

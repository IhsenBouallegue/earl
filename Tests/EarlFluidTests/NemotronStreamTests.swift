import Foundation
import Testing
@testable import EarlFluid

/// L-1: the live transcript model, without loading it.
struct NemotronStreamTests {
    @Test func modelIsInstalledOnlyWithAllParts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earl-nemotron-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = NemotronStream.Model(location: root)
        #expect(!model.isInstalled)
        try FileManager.default.createDirectory(at: model.variantDir, withIntermediateDirectories: true)
        for name in ["preprocessor.mlmodelc", "encoder_v2.mlmodelc", "decoder.mlmodelc", "joint.mlmodelc"] {
            try FileManager.default.createDirectory(at: model.variantDir.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        #expect(!model.isInstalled)
        try Data("{}".utf8).write(to: model.variantDir.appendingPathComponent("metadata.json"))
        #expect(model.isInstalled)
        #expect(model.variantDir.path.hasSuffix("/multilingual/1120ms"))
        #expect(NemotronStream.Model(location: root, language: "de-DE").variantDir.path.hasSuffix("/latin/1120ms"))
    }
}

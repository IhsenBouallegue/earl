import CoreML
import EarlStages
import FluidAudio
import Foundation

// R2-5: FluidAudio's streaming Sortformer as the live stage's diarizer.

/// The streaming Sortformer model: fast v2.1, palettized (106 MB instead of
/// 230 MB, and the same faces on the T-1 meetings).
package enum LiveSpeakerModel {
    package static let name = "Streaming Sortformer"
    package static let detail = "Tells up to four voices apart as they talk, for the faces on the recording screen"
    package static let approxSize = "106 MB"

    package static let config: SortformerConfig = {
        var config = SortformerConfig.fastV2_1
        config.precision = .palettized
        return config
    }()

    package static func repoDir(in dir: URL) -> URL { dir.appendingPathComponent(Repo.sortformer.folderName, isDirectory: true) }
    package static func modelURL(in dir: URL) -> URL { repoDir(in: dir).appendingPathComponent(ModelNames.Sortformer.bundle(for: config) ?? "") }

    /// Checked before loading: FluidAudio would otherwise download a missing model on its own.
    package static func isInstalled(in dir: URL) -> Bool {
        FileManager.default.fileExists(atPath: modelURL(in: dir).appendingPathComponent("coremldata.bin").path)
    }

    /// Loads the installed model straight from disk, so nothing is downloaded here.
    package static func load(from dir: URL) throws -> SortformerModels {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        return try SortformerModels(config: config, main: MLModel(contentsOf: modelURL(in: dir), configuration: configuration))
    }

    package static func download(to dir: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await SortformerModels.loadFromHuggingFace(config: config, cacheDirectory: dir) { p in
            progress(p.fractionCompleted)
        }
    }
}

package final class SortformerStream: LiveDiarizing {
    private let diarizer: SortformerDiarizer
    package let frameSeconds: Double
    private let slots: Int

    package init(models: SortformerModels, config: SortformerConfig = LiveSpeakerModel.config) {
        diarizer = SortformerDiarizer(config: config)
        diarizer.initialize(models: models)
        frameSeconds = Double(config.frameDurationSeconds)
        slots = config.numSpeakers
    }

    package func feed(_ samples: [Float]) throws -> LiveFrames {
        guard let r = try diarizer.process(samples: samples)?.chunkResult else { return LiveFrames() }
        var frames = LiveFrames(start: Double(r.startFrame) * frameSeconds)
        for f in 0..<r.finalizedFrameCount {
            frames.finalized.append((0..<slots).map { r.probability(speaker: $0, frame: f, numSpeakers: slots) })
        }
        if r.tentativeFrameCount > 0 {
            frames.latest = (0..<slots).map { r.tentativeProbability(speaker: $0, frame: r.tentativeFrameCount - 1, numSpeakers: slots) }
        } else {
            frames.latest = frames.finalized.last
        }
        return frames
    }
}


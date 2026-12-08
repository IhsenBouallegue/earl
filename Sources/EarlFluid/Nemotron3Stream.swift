import CoreML
import EarlStages
import FluidAudio
import Foundation

// L-1 bench: FluidAudio's Nemotron 3 Diarization (a streaming Sortformer with
// eight voice slots) as a candidate for the live stage's diarizer. Measured
// against SortformerStream in the bench (`tools/lab.sh live-speakers
// sortformer,nemotron3`); the app doesn't use it.

/// The Nemotron 3 Diarization model. The default preset is `low`: the model
/// card's 1.04 s streaming profile (0.72 s of audio per call plus 0.32 s of
/// right context), the same latency as the streaming Sortformer's fast v2.1.
package struct LiveSpeakerModel3 {
    package static let name = "Nemotron 3 Diarization"
    package static let detail = "Tells up to eight voices apart as they talk"
    package static let approxSize = "190 MB"
    package static let defaultPreset = "low"

    package let config: Nemotron3Config
    /// The folder holding the download (`nemotron-3-diarization-coreml/` goes inside).
    package let dir: URL

    /// `preset` is one of FluidAudio's names (low, fast, verylow, …); nil if unknown.
    package init?(in dir: URL, preset: String = defaultPreset) {
        guard let config = Nemotron3Config.preset(named: preset), !config.splitGraph else { return nil }
        self.config = config
        self.dir = dir
    }

    package var repoDir: URL { dir.appendingPathComponent(Repo.nemotron3Diarization.folderName, isDirectory: true) }
    package var modelURL: URL { repoDir.appendingPathComponent("\(config.hubSubdirectory)/\(config.modelFileName)") }
    package var silenceURL: URL { repoDir.appendingPathComponent(ModelNames.Nemotron3.silenceEmbeddingFile) }

    /// Checked before loading: FluidAudio would otherwise download a missing model on its own.
    package var isInstalled: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: modelURL.appendingPathComponent("coremldata.bin").path)
            && fm.fileExists(atPath: silenceURL.path)
    }

    /// Loads the installed model straight from disk, so nothing is downloaded here.
    package func load() throws -> Nemotron3Models {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        let model = try MLModel(contentsOf: modelURL, configuration: configuration)
        let data = try Data(contentsOf: silenceURL)
        let silence = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        guard silence.count == config.preEncoderDims else {
            throw Nemotron3Error.modelLoadFailed("\(silenceURL.lastPathComponent) has \(silence.count) values, not \(config.preEncoderDims)")
        }
        return try Nemotron3Models(config: config, model: model, silenceEmbedding: silence)
    }

    package func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await Nemotron3Models.loadFromHuggingFace(config: config, cacheDirectory: dir) { p in
            progress(p.fractionCompleted)
        }
    }
}

/// Nemotron 3's streaming diarizer behind `LiveDiarizing`. Its eight slots are
/// passed through as they are: `LiveFaces` takes any number of slots, and the
/// stage's looks repeat after their count. Every frame it returns is final
/// (it has no tentative frames like the Sortformer stream), so the newest
/// finalized frame is also the one that says who talks now.
package final class Nemotron3Stream: LiveDiarizing {
    private let diarizer: Nemotron3Diarizer
    package let frameSeconds: Double
    private let slots: Int
    private var emitted = 0

    package init(models: Nemotron3Models, config: Nemotron3Config) {
        diarizer = Nemotron3Diarizer(config: config, models: models)
        frameSeconds = Double(config.outputFrameSeconds)
        slots = config.numSpeakers
    }

    package func feed(_ samples: [Float]) throws -> LiveFrames {
        diarizer.appendAudio(samples)
        let results = try diarizer.processBufferedAudio()
        var frames = LiveFrames(start: Double(emitted) * frameSeconds)
        for r in results {
            for f in 0..<r.frameCount {
                frames.finalized.append(Array(r.probabilities[(f * slots)..<((f + 1) * slots)]))
            }
        }
        emitted += frames.finalized.count
        frames.latest = frames.finalized.last
        return frames
    }
}

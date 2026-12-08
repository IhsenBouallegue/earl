import CoreML
import EarlCore
import EarlStages
import FluidAudio
import Foundation

/// L-1: NVIDIA's Nemotron 3.5 ASR Streaming 0.6B (multilingual) through
/// FluidAudio, 1120 ms chunks on the Neural Engine, as a live recognizer.
package final class NemotronStream: LiveRecognizing, @unchecked Sendable {
    /// The downloadable model: one variant folder per language family
    /// (`auto` → multilingual, `de-DE` and other Latin languages → latin).
    package struct Model: DownloadableModel {
        package static let displayName = "Nemotron 3.5 Streaming"
        package static let approxSize = "570 MB"
        package static let chunkMs = 1120

        package var id = "live-transcript"
        package var name = Model.displayName
        /// `<modelsDir>/live-transcript`.
        package var location: URL
        package var language = "auto"

        package init(location: URL, language: String = "auto") {
            self.location = location
            self.language = language
        }

        /// Where FluidAudio puts the variant for `language`.
        package var variantDir: URL {
            location.appendingPathComponent(Repo.nemotronMultilingual.folderName, isDirectory: true)
                .appendingPathComponent(StreamingNemotronMultilingualAsrManager.languageDirectory(for: language), isDirectory: true)
                .appendingPathComponent("\(Self.chunkMs)ms", isDirectory: true)
        }

        /// Installed when the variant holds every part: preprocessor, encoder
        /// (`encoder_v2` at 1120 ms), decoder, joint and metadata.json.
        package static func isComplete(_ dir: URL) -> Bool {
            let has = { (name: String) in FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) }
            return has("preprocessor.mlmodelc") && (has("encoder.mlmodelc") || has("encoder_v2.mlmodelc"))
                && has("decoder.mlmodelc") && has("joint.mlmodelc") && has("metadata.json")
        }

        package var isInstalled: Bool { Self.isComplete(variantDir) }

        package var installedBytes: Int64? {
            guard isInstalled else { return nil }
            let files = FileManager.default.enumerator(at: location, includingPropertiesForKeys: [.fileSizeKey])
            var total: Int64 = 0
            while let url = files?.nextObject() as? URL {
                total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            return total
        }

        package func download(progress: @escaping @Sendable (Double) -> Void) async throws {
            _ = try await StreamingNemotronMultilingualAsrManager.downloadVariant(
                languageCode: language, chunkMs: Self.chunkMs, to: location) { p in progress(p.fractionCompleted) }
        }
    }

    private let manager: StreamingNemotronMultilingualAsrManager
    private let language: String
    /// Track seconds at the last reset: the stream's timings start at 0 there.
    private var origin = 0.0
    private var fed = 0
    /// How many of the stream's words were returned already.
    private var returned = 0

    /// `count` streams over one loaded copy of the model (one per track):
    /// the graphs are shared, each stream keeps only its own state. Stops
    /// between loads when its task is cancelled (recording stopped meanwhile).
    package static func streams(_ count: Int, model: Model) async throws -> [NemotronStream] {
        guard model.isInstalled else { throw PipelineError.message("\(Model.displayName) isn't downloaded.") }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        try Task.checkCancellation()
        let shared = try await StreamingNemotronMultilingualAsrManager.preloadShared(from: model.variantDir, configuration: configuration)
        var streams: [NemotronStream] = []
        for _ in 0..<count {
            try Task.checkCancellation()
            let manager = StreamingNemotronMultilingualAsrManager(configuration: configuration)
            try await manager.loadFromShared(shared)
            await manager.setLanguage(model.language)
            streams.append(NemotronStream(manager: manager, language: model.language))
        }
        return streams
    }

    private init(manager: StreamingNemotronMultilingualAsrManager, language: String) {
        self.manager = manager
        self.language = language
    }

    /// Loads an installed model on its own; never downloads.
    package init(model: Model) async throws {
        guard model.isInstalled else { throw PipelineError.message("\(Model.displayName) isn't downloaded.") }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        manager = StreamingNemotronMultilingualAsrManager(configuration: configuration)
        language = model.language
        try await manager.loadModels(from: model.variantDir)
        await manager.setLanguage(language)
    }

    package func feed(_ samples: [Float]) async throws -> [TimedWord] {
        fed += samples.count
        _ = try await manager.process(samples: samples)
        let words = buildWordTimings(from: await manager.getTokenTimings())
        // The last word may still grow by another sub-word token: hold it back.
        let settled = max(returned, words.count - 1)
        defer { returned = settled }
        return words[returned..<settled].map { TimedWord(text: $0.word, start: origin + $0.startTime, end: origin + $0.endTime) }
    }

    package func reset() async {
        await manager.reset()
        await manager.setLanguage(language)
        origin = Double(fed) / 16000
        returned = 0
    }

    /// Words held back by `feed` (the last, possibly unfinished one), for the end of a run.
    package func pending() async -> [TimedWord] {
        let words = buildWordTimings(from: await manager.getTokenTimings())
        return words[min(returned, words.count)...].map { TimedWord(text: $0.word, start: origin + $0.startTime, end: origin + $0.endTime) }
    }
}

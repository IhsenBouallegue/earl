import EarlCore
import EarlStages
import FluidAudio
import Foundation

// R2-2: tells the voices on a track apart (speaker diarization) with
// FluidAudio's offline pipeline: pyannote segmentation, WeSpeaker embeddings
// and VBx clustering, as Core ML models on the Neural Engine.

/// Who spoke when on one track. Speaker indices are 0-based and local to the track.
package struct PyannoteSeparator: SpeakerSeparator {
    package static let modelName = "pyannote + WeSpeaker"
    package static let modelDetail = "pyannote segmentation, WeSpeaker voice prints and VBx clustering, on the Neural Engine"
    package static let approxSize = "22 MB"

    package var modelsDir: URL
    package var config = PyannoteSeparator.defaultConfig
    /// Merges a quiet person's voice back together when the clustering split
    /// it into tiny voices, and folds voices of under 3 s, which on the
    /// synthetic meetings were never a real person (see SpeakerConsolidation).
    /// nil turns it off.
    package var consolidation: SpeakerConsolidation.Options? = .init(foldSeconds: 3)

    package init(modelsDir: URL, config: OfflineDiarizerConfig = PyannoteSeparator.defaultConfig,
         consolidation: SpeakerConsolidation.Options? = .init(foldSeconds: 3)) {
        self.modelsDir = modelsDir
        self.config = config
        self.consolidation = consolidation
    }

    package var name: String { Self.modelName }
    package var isReady: Bool { isInstalled }
    package func separate(_ audio: URL) async throws -> Diarization { try await run(audio: audio) }

    /// FluidAudio's pyannote defaults, tuned on the speaker evaluation (tools/lab.sh speakers): a
    /// window every second instead of every two, and voice prints from speech
    /// as short as 0.4 s, so one- or two-second replies get their own speaker
    /// instead of being absorbed by a neighbour (≈90 % → 96 % of words right,
    /// at about twice the diarization time).
    package static var defaultConfig: OfflineDiarizerConfig {
        var config = OfflineDiarizerConfig()
        config.segmentation.stepRatio = 0.1
        config.embedding.minSegmentDurationSeconds = 0.4
        // L-1: overlapping speech kept (FluidAudio 0.18 default): 88.1 % of words
        // to the right speaker against 87.5 % exclusive, 12 synthetic meetings.
        config.postProcessing.exclusiveSegments = false
        return config
    }

    /// Everything FluidAudio's offline pipeline loads, relative to `repoDir`.
    package static let requiredFiles = [
        ModelNames.OfflineDiarizer.segmentationFile, ModelNames.OfflineDiarizer.fbankFile,
        ModelNames.OfflineDiarizer.embeddingFile, ModelNames.OfflineDiarizer.pldaRhoFile,
    ].map { "\($0)/coremldata.bin" } + [ModelNames.OfflineDiarizer.pldaParameters]

    package var repoDir: URL { modelsDir.appendingPathComponent(Repo.diarizer.folderName, isDirectory: true) }

    /// Checked before every run: FluidAudio would otherwise download missing
    /// models on its own, without the user seeing it.
    package var isInstalled: Bool {
        Self.requiredFiles.allSatisfy { FileManager.default.fileExists(atPath: repoDir.appendingPathComponent($0).path) }
    }

    package var installedBytes: Int64 {
        let files = FileManager.default.enumerator(at: repoDir, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let url = files?.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    /// Downloads and compiles the models into `modelsDir`, reporting progress 0...1.
    package func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await OfflineDiarizerModels.load(from: modelsDir) { p in progress(p.fractionCompleted) }
    }

    package func run(audio: URL, minSpeakers: Int? = nil, maxSpeakers: Int? = nil) async throws -> Diarization {
        guard isInstalled else { throw PipelineError.message("The speaker model isn't downloaded.") }
        var config = config
        config.clustering.minSpeakers = minSpeakers
        config.clustering.maxSpeakers = maxSpeakers
        let manager = OfflineDiarizerManager(config: config)
        manager.initialize(models: try await OfflineDiarizerModels.load(from: modelsDir))
        let result = try await manager.process(audio)
        let diarization = Self.convert(result)
        return consolidation.map { SpeakerConsolidation.consolidate(diarization, options: $0) } ?? diarization
    }

    /// FluidAudio labels voices "S1", "S2", …; renumber them 0, 1, … by first appearance.
    private static func convert(_ result: DiarizationResult) -> Diarization {
        var index: [String: Int] = [:]
        var seconds: [Int: Double] = [:]
        var segments: [(start: Double, end: Double, speaker: Int)] = []
        for seg in result.segments.sorted(by: { $0.startTimeSeconds < $1.startTimeSeconds }) {
            let i = index[seg.speakerId] ?? index.count
            index[seg.speakerId] = i
            segments.append((Double(seg.startTimeSeconds), Double(seg.endTimeSeconds), i))
            seconds[i, default: 0] += Double(seg.durationSeconds)
        }
        let speakers = index.sorted { $0.value < $1.value }.map { id, i in
            (index: i, embedding: result.speakerDatabase?[id] ?? [], seconds: seconds[i] ?? 0)
        }
        return Diarization(segments: segments, speakers: speakers)
    }
}


import EarlCore
import FluidAudio
import Foundation
import NaturalLanguage
import SwiftUI

// Parakeet Ultra (Moondream's post-trained Parakeet TDT v3, through
// FluidAudio) as a second transcriber next to whisper.cpp. It runs on the
// Neural Engine instead of the GPU, so a meeting transcribes without the fans
// coming on. 25 European languages, found on its own; no vocabulary prompt.
// Measured against Whisper in docs/benchmarks.md (December 2026).

extension Prefs.Key {
    static let transcriptionEngine = "transcriptionEngine"
}

/// Which transcriber Earl runs. Stored as its raw value.
enum TranscriptionEngine: String, CaseIterable {
    case whisper
    case parakeetUltra

    static var current: TranscriptionEngine {
        Prefs.defaults.string(forKey: Prefs.Key.transcriptionEngine).flatMap(TranscriptionEngine.init) ?? .whisper
    }

    /// The model the job and the menu bar name: Whisper's file, or Parakeet Ultra.
    static var currentModelName: String {
        current == .parakeetUltra ? ParakeetEngine.modelName : WhisperModelOption.displayName(forPath: Prefs.whisperModel)
    }

    /// Whether the chosen transcriber can run now.
    static var currentIsInstalled: Bool {
        current == .parakeetUltra ? ParakeetEngine.isInstalled
            : FileManager.default.fileExists(atPath: Prefs.whisperModel)
    }
}

extension Prefs {
    /// FluidAudio keeps the model's repo in a folder of its own under this one.
    static let parakeetModelsDir = modelsDir.appendingPathComponent("parakeet", isDirectory: true)
}

/// Parakeet Ultra, producing the same phrases Whisper's word-level output
/// does, so diarization, cleanup and turns run unchanged.
struct ParakeetEngine {
    static let modelName = "Parakeet Ultra"
    static let approxSize = "630 MB"
    static let note = "Runs on the Neural Engine: cool and quiet, about twice as fast. No vocabulary hints."

    let manager: AsrManager

    static var repoDir: URL { repoDir(in: Prefs.parakeetModelsDir) }
    static func repoDir(in dir: URL, ultra: Bool = true) -> URL {
        dir.appendingPathComponent((ultra ? Repo.parakeetUltra : Repo.parakeetV3).folderName, isDirectory: true)
    }

    /// Checked before every run: FluidAudio would otherwise download a
    /// missing model on its own, without the user seeing it.
    static var isInstalled: Bool { AsrModels.modelsExist(at: repoDir, version: .ultra) }

    static var installedBytes: Int64 {
        let files = FileManager.default.enumerator(at: repoDir, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let url = files?.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await AsrModels.download(to: repoDir, version: .ultra) { p in progress(p.fractionCompleted) }
    }

    /// Loads the installed model. `dir` and `ultra` are for the evaluation,
    /// which also runs plain v3 and downloads into a folder of its own.
    static func load(from dir: URL = Prefs.parakeetModelsDir, ultra: Bool = true) async throws -> ParakeetEngine {
        let models = try await AsrModels.downloadAndLoad(to: repoDir(in: dir, ultra: ultra), version: ultra ? .ultra : .v3)
        return ParakeetEngine(manager: AsrManager(config: .default, models: models))
    }

    /// The words of one 16 kHz track. `gateMic`: see `gated`.
    func words(_ audio: URL, gate: MicGate? = nil) async throws -> [TimedWord] {
        var state = TdtDecoderState.make(decoderLayers: 2)
        let result: ASRResult
        if let gate {
            let samples = try await Self.gated(try AudioConverter().resampleAudioFile(audio), gate: gate)
            guard samples.contains(where: { $0 != 0 }) else { return [] }
            result = try await manager.transcribe(samples, decoderState: &state)
        } else {
            result = try await manager.transcribe(audio, decoderState: &state)
        }
        return buildWordTimings(from: result.tokenTimings ?? []).map {
            TimedWord(text: " " + $0.word, start: $0.startTime, end: $0.endTime)
        }
    }

    /// What the mic keeps before Parakeet hears it. Whisper runs with Silero
    /// VAD; Parakeet would otherwise get the raw mic, and on a headset turns
    /// the call leaking into it, about 40 dB under the wearer's voice, into
    /// made-up words.
    struct MicGate: OptionSet {
        let rawValue: Int
        /// Silero's speech regions only.
        static let vad = MicGate(rawValue: 1)
        /// Drops regions more than 25 dB under the track's loud speech.
        static let level = MicGate(rawValue: 2)
        static let app: MicGate = [.vad, .level]

        /// `vad`, `level` or `vad+level`, as the evaluation's environment names it.
        init?(_ name: String) {
            var gate: MicGate = []
            if name.contains("vad") { gate.insert(.vad) }
            if name.contains("level") { gate.insert(.level) }
            if gate.isEmpty { return nil }
            self = gate
        }

        init(rawValue: Int) { self.rawValue = rawValue }
    }

    /// Silences what the gate drops, so timings stay those of the track.
    static func gated(_ samples: [Float], gate: MicGate) async throws -> [Float] {
        let rate = 16000
        var regions: [Range<Int>]
        if gate.contains(.vad) {
            let vad = try await VadManager()
            regions = try await vad.segmentSpeech(samples).map {
                max(0, Int($0.startTime * Double(rate)))..<min(samples.count, Int($0.endTime * Double(rate)))
            }.filter { !$0.isEmpty }
        } else {
            regions = stride(from: 0, to: samples.count, by: rate).map { $0..<min(samples.count, $0 + rate) }
        }
        if gate.contains(.level) { regions = loudRegions(regions, of: samples) }
        var out = [Float](repeating: 0, count: samples.count)
        for r in regions { out.replaceSubrange(r, with: samples[r]) }
        return out
    }

    /// The regions within 25 dB of the track's loud speech (its 90th
    /// percentile region): the wearer's voice, not what leaks into the mic.
    static func loudRegions(_ regions: [Range<Int>], of samples: [Float], margin: Double = 25) -> [Range<Int>] {
        guard !regions.isEmpty else { return [] }
        let levels = regions.map { r -> Double in
            var sum = 0.0
            for i in r { sum += Double(samples[i] * samples[i]) }
            return 10 * log10(max(sum / Double(r.count), 1e-12))
        }
        let loud = levels.sorted()[Int(Double(levels.count - 1) * 0.9)]
        return zip(regions, levels).filter { $0.1 > loud - margin }.map(\.0)
    }

    /// Groups words the way `Transcriber.parsePhrases` does: a new phrase
    /// after a pause of a second, a sentence end, or 200 characters.
    static func phrases(_ words: [TimedWord], speaker: String) -> [Phrase] {
        var groups: [[TimedWord]] = []
        for word in words {
            if let last = groups.last?.last, word.start - last.end < 1, let end = last.text.last, !".?!".contains(end),
               groups[groups.count - 1].reduce(0, { $0 + $1.text.count }) < 200 {
                groups[groups.count - 1].append(word)
            } else {
                groups.append([word])
            }
        }
        return groups.map { words in
            let text = words.map(\.text).joined().trimmingCharacters(in: .whitespaces)
            return Phrase(turn: Turn(start: words[0].start, end: words[words.count - 1].end, speaker: speaker, text: text),
                          words: words)
        }
    }

    /// Parakeet doesn't say which language it heard; the notes need one.
    /// Whisper's codes ("de", "en"), from the text itself.
    static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage.map { String($0.rawValue.prefix(2)) }
    }
}

/// Download state of Parakeet Ultra, shared by Settings and processing.
@MainActor
final class ParakeetModel: ObservableObject {
    static let shared = ParakeetModel()

    @Published private(set) var installedBytes: Int64?
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?

    private var task: Task<Void, Never>?

    init() { refresh() }

    func refresh() {
        installedBytes = ParakeetEngine.isInstalled ? ParakeetEngine.installedBytes : nil
    }

    func download() {
        guard task == nil else { return }
        error = nil
        progress = 0
        task = Task {
            do {
                try await ParakeetEngine.download { p in
                    Task { @MainActor in if self.progress != nil { self.progress = p } }
                }
                // Downloading it is choosing it.
                Prefs.defaults.set(TranscriptionEngine.parakeetUltra.rawValue, forKey: Prefs.Key.transcriptionEngine)
            } catch {
                if !Task.isCancelled { self.error = "Download failed: \(error.localizedDescription)" }
            }
            progress = nil
            task = nil
            refresh()
        }
    }

    func cancel() { task?.cancel() }

    func delete() {
        try? FileManager.default.trashItem(at: ParakeetEngine.repoDir, resultingItemURL: nil)
        if TranscriptionEngine.current == .parakeetUltra {
            Prefs.defaults.set(TranscriptionEngine.whisper.rawValue, forKey: Prefs.Key.transcriptionEngine)
        }
        refresh()
    }
}

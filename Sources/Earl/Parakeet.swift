import EarlCore
import EarlAudio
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
            let samples = try await MicGate.apply(gate, samples: try AudioConverter().resampleAudioFile(audio), speech: Self.sileroRegions)
            guard samples.contains(where: { $0 != 0 }) else { return [] }
            result = try await manager.transcribe(samples, decoderState: &state)
        } else {
            result = try await manager.transcribe(audio, decoderState: &state)
        }
        return buildWordTimings(from: result.tokenTimings ?? []).map {
            TimedWord(text: " " + $0.word, start: $0.startTime, end: $0.endTime)
        }
    }

    /// Silero's speech regions, as sample ranges of a 16 kHz track: the VAD
    /// half of the mic gate.
    static func sileroRegions(_ samples: [Float]) async throws -> [Range<Int>] {
        let rate = 16000.0
        let vad = try await VadManager()
        return try await vad.segmentSpeech(samples).map {
            max(0, Int($0.startTime * rate))..<min(samples.count, Int($0.endTime * rate))
        }.filter { !$0.isEmpty }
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

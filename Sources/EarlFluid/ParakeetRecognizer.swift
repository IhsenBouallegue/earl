import EarlAudio
import EarlCore
import EarlStages
import FluidAudio
import Foundation
import NaturalLanguage

// Parakeet Ultra (Moondream's post-trained Parakeet TDT v3, through
// FluidAudio) as a second transcriber next to whisper.cpp. It runs on the
// Neural Engine instead of the GPU, so a meeting transcribes without the fans
// coming on. 25 European languages, found on its own; no vocabulary prompt.
// Measured against Whisper in docs/benchmarks.md (December 2026).

/// Parakeet Ultra, producing the same phrases Whisper's word-level output
/// does, so diarization, cleanup and turns run unchanged.
package struct ParakeetEngine {
    package static let modelName = "Parakeet Ultra"
    package static let approxSize = "630 MB"
    package static let note = "Runs on the Neural Engine: cool and quiet, about twice as fast. No vocabulary hints."

    package let manager: AsrManager

    package static func repoDir(in dir: URL, ultra: Bool = true) -> URL {
        dir.appendingPathComponent((ultra ? Repo.parakeetUltra : Repo.parakeetV3).folderName, isDirectory: true)
    }

    /// Loads the installed model. `dir` and `ultra` are for the evaluation,
    /// which also runs plain v3 and downloads into a folder of its own.
    package static func load(from dir: URL, ultra: Bool = true) async throws -> ParakeetEngine {
        let models = try await AsrModels.downloadAndLoad(to: repoDir(in: dir, ultra: ultra), version: ultra ? .ultra : .v3)
        return ParakeetEngine(manager: AsrManager(config: .default, models: models))
    }

    /// The words of one 16 kHz track, through `gate` when given (see `MicGate`).
    package func words(_ audio: URL, gate: MicGate? = nil) async throws -> [TimedWord] {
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
    package static func sileroRegions(_ samples: [Float]) async throws -> [Range<Int>] {
        let rate = 16000.0
        let vad = try await VadManager()
        return try await vad.segmentSpeech(samples).map {
            max(0, Int($0.startTime * rate))..<min(samples.count, Int($0.endTime * rate))
        }.filter { !$0.isEmpty }
    }

    /// Groups words the way `WhisperRecognizer.parsePhrases` does: a new phrase
    /// after a pause of a second, a sentence end, or 200 characters.
    package static func phrases(_ words: [TimedWord], speaker: String) -> [Phrase] {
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
    package static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage.map { String($0.rawValue.prefix(2)) }
    }

    package init(manager: AsrManager) {
        self.manager = manager
    }
}

extension ParakeetEngine {
    /// Whether the models are in `dir`. Checked before every run: FluidAudio
    /// would otherwise download a missing model on its own, without the user
    /// seeing it.
    package static func isInstalled(in dir: URL, ultra: Bool = true) -> Bool {
        AsrModels.modelsExist(at: repoDir(in: dir, ultra: ultra), version: ultra ? .ultra : .v3)
    }

    package static func download(to dir: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await AsrModels.download(to: repoDir(in: dir), version: .ultra) { p in progress(p.fractionCompleted) }
    }
}

/// Parakeet as the pipeline's recognizer: word timings on every track, the
/// mic gated so a headset's leaking call isn't transcribed.
package final class ParakeetRecognizer: SpeechRecognizer, @unchecked Sendable {
    package let modelsDir: URL
    package let ultra: Bool
    /// What the mic keeps; nil hears it all (the evaluation compares both).
    package var micGate: MicGate?
    private var engine: ParakeetEngine?

    package init(modelsDir: URL, ultra: Bool = true, micGate: MicGate? = .app) {
        self.modelsDir = modelsDir
        self.ultra = ultra
        self.micGate = micGate
    }

    package var name: String { ultra ? ParakeetEngine.modelName : "Parakeet TDT v3" }
    package var traits: RecognizerTraits {
        RecognizerTraits(takesVocabulary: false, findsLanguage: true, alwaysWordLevel: true, runsOn: "Neural Engine")
    }
    package var isReady: Bool { ParakeetEngine.isInstalled(in: modelsDir, ultra: ultra) }
    package var notReadyMessage: String {
        "Parakeet Ultra isn't downloaded. Download it or choose a Whisper model under the hood."
    }

    /// Loaded once for both tracks: after the first compile for the
    /// Neural Engine (about a minute, once), loading takes a tenth of a second.
    package func prepare(log: URL) async throws {
        engine = try await ParakeetEngine.load(from: modelsDir, ultra: ultra)
        LogFile(log).write("Transcribing with \(ParakeetEngine.modelName) on the Neural Engine.")
    }

    /// The same phrases Whisper's word-level output gives.
    package func recognize(_ audio: URL, track: String, speaker: String, wordLevel: Bool, context: RecognitionContext,
                           onEvent: @escaping @MainActor (PipelineEvent) -> Void) async throws -> RecognizedTrack {
        if engine == nil { try await prepare(log: context.log) }
        guard let engine else { return RecognizedTrack(phrases: [], language: nil) }
        await onEvent(.progress(0))
        let words = try await engine.words(audio, gate: speaker == "Me" ? micGate : nil)
        let phrases = ParakeetEngine.phrases(words, speaker: speaker)
        for phrase in phrases { await onEvent(.segment(phrase.turn)) }
        await onEvent(.progress(1))
        let text = phrases.map(\.turn.text).joined(separator: " ")
        return RecognizedTrack(phrases: phrases, language: text.isEmpty ? nil : ParakeetEngine.language(of: text))
    }
}

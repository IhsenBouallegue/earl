import EarlAudio
import EarlCore
import EarlStages
import Foundation

/// whisper.cpp's command-line tool as a recognizer, on the GPU. Takes the
/// vocabulary as its initial prompt; finds the language when asked "auto".
package struct WhisperRecognizer: SpeechRecognizer {
    /// The `whisper-cli` executable, the model file and Silero's VAD model
    /// (skipped when the file isn't there).
    package var path: String
    package var model: String
    package var vadModel: String

    package init(path: String, model: String, vadModel: String) {
        self.path = path
        self.model = model
        self.vadModel = vadModel
    }

    package var name: String { URL(fileURLWithPath: model).lastPathComponent }
    package var traits: RecognizerTraits {
        RecognizerTraits(takesVocabulary: true, findsLanguage: true, alwaysWordLevel: false, runsOn: "GPU")
    }

    package var isReady: Bool {
        FileManager.default.isExecutableFile(atPath: path) && FileManager.default.fileExists(atPath: model)
    }

    package var notReadyMessage: String {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return "Earl's transcriber is missing (\(path)). Install Earl again from the latest download."
        }
        return "Whisper model not found at \(model). Choose or download one under the hood."
    }

    package func prepare(log: URL) async throws {}

    package func recognize(_ audio: URL, track: String, speaker: String, wordLevel: Bool, context: RecognitionContext,
                           onEvent: @escaping @MainActor (PipelineEvent) -> Void) async throws -> RecognizedTrack {
        let outBase = context.folder.appendingPathComponent("whisper-\(track)")
        let promptWords = context.promptWords
        var args = ["-m", model, "-f", audio.path, "-l", context.language, "-oj", "-of", outBase.path, "-np", "-pp",
                    "-t", "\(min(8, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)))"]
        if FileManager.default.fileExists(atPath: vadModel) {
            // Voice activity detection skips silence, which stops Whisper from
            // hallucinating text during quiet stretches.
            args += ["--vad", "-vm", vadModel]
        }
        // Q-1: keeps the vocabulary in effect for the whole recording
        // without leaving room for Whisper's own text to condition on
        // itself (see `VocabularyPrompt.maxContext`). Applied on both
        // tracks, and even with no prompt: -mc 0 then just turns off
        // whisper.cpp's per-segment self-conditioning.
        args += ["--carry-initial-prompt", "-mc", "\(VocabularyPrompt.maxContext(for: context.prompt))"]
        if let prompt = context.prompt {
            // Biases Whisper towards the vocabulary's spellings (R1-3).
            args += ["--prompt", prompt]
        }
        if wordLevel {
            // One segment per word: its times are the only word timings that
            // survive --vad (the -ojf token times are in VAD-trimmed time).
            // They let segments that span two voices be split, and let a long
            // undiarized track be regrouped into phrases (Q-1).
            args += ["-ml", "1", "-sow"]
        }
        try await ProcessRunner.run(path, args, log: context.log) { line, isError in
            if isError {
                if let p = Self.parseProgress(line) { await onEvent(.progress(p)) }
                if let lang = Self.parseLanguage(line) { await onEvent(.language(lang)) }
            } else if let seg = Self.parseSegment(line, speaker: speaker, promptWords: promptWords) {
                await onEvent(.segment(seg))
            }
        }
        let json = outBase.appendingPathExtension("json")
        if wordLevel {
            let words = try Self.parsePhrases(json, speaker: speaker, promptWords: promptWords)
            return RecognizedTrack(phrases: words.phrases, language: words.language)
        }
        // Whole segments: no word timings to keep.
        let parsed = try Self.parse(json, speaker: speaker, promptWords: promptWords)
        return RecognizedTrack(phrases: parsed.turns.map { Phrase(turn: $0, words: []) }, language: parsed.language)
    }

    // MARK: - Parsing live output

    private static let segmentRegex = try! NSRegularExpression(
        pattern: #"^\[(\d+):(\d+):(\d+\.\d+) --> (\d+):(\d+):(\d+\.\d+)\]\s*(.*)$"#)

    package static func parseSegment(_ line: String, speaker: String, promptWords: Set<String> = []) -> Turn? {
        let ns = line as NSString
        guard let m = segmentRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func num(_ i: Int) -> Double { Double(ns.substring(with: m.range(at: i))) ?? 0 }
        let text = ns.substring(with: m.range(at: 7)).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !isNoise(text, promptWords: promptWords) else { return nil }
        return Turn(start: num(1) * 3600 + num(2) * 60 + num(3), end: num(4) * 3600 + num(5) * 60 + num(6),
                    speaker: speaker, text: text)
    }

    package static func parseProgress(_ line: String) -> Double? {
        guard let r = line.range(of: "progress =") else { return nil }
        let digits = line[r.upperBound...].filter(\.isNumber)
        return Double(digits).map { min(1, $0 / 100) }
    }

    package static func parseLanguage(_ line: String) -> String? {
        guard let r = line.range(of: "auto-detected language: ") else { return nil }
        return line[r.upperBound...].split(separator: " ").first.map(String.init)
    }

    // MARK: - Final output

    private struct WhisperOutput: Decodable {
        struct Segment: Decodable {
            struct Offsets: Decodable { let from: Int; let to: Int }
            let offsets: Offsets
            let text: String
        }
        struct Result: Decodable { let language: String? }
        let result: Result?
        let transcription: [Segment]
    }

    package static func parse(_ url: URL, speaker: String, promptWords: Set<String> = []) throws -> (turns: [Turn], language: String?) {
        // whisper.cpp can split multi-byte characters across tokens; repair
        // invalid UTF-8 before decoding.
        let raw = try Data(contentsOf: url)
        let data = Data(String(decoding: raw, as: UTF8.self).utf8)
        let output = try JSONDecoder().decode(WhisperOutput.self, from: data)
        let turns: [Turn] = output.transcription.compactMap { seg in
            let text = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isNoise(text, promptWords: promptWords) else { return nil }
            // Q-1: an invented "Alex Weber:" at the start of a sentence, not real speech.
            let stripped = VocabularyPrompt.stripInventedLabels(text, promptWords: promptWords)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stripped.isEmpty else { return nil }
            return Turn(start: Double(seg.offsets.from) / 1000, end: Double(seg.offsets.to) / 1000,
                        speaker: speaker, text: stripped)
        }
        return (turns, output.result?.language)
    }

    /// Reads word-per-segment output (`-ml 1 -sow`) and groups the words back
    /// into phrases: a new one starts after a pause of a second, at the end of a
    /// sentence, or past 200 characters.
    package static func parsePhrases(_ url: URL, speaker: String, promptWords: Set<String> = []) throws
        -> (phrases: [Phrase], language: String?) {
        let raw = try Data(contentsOf: url)
        let data = Data(String(decoding: raw, as: UTF8.self).utf8)
        let output = try JSONDecoder().decode(WhisperOutput.self, from: data)
        var timed: [TimedWord] = []
        for seg in output.transcription {
            let trimmed = seg.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !isNoise(trimmed) else { continue }
            timed.append(TimedWord(text: seg.text, start: Double(seg.offsets.from) / 1000, end: Double(seg.offsets.to) / 1000))
        }
        var groups: [[TimedWord]] = []
        for word in StretchedWords.fix(timed) { // V-1: words that swallowed a pause VAD cut out
            if let last = groups.last?.last, word.start - last.end < 1, let end = last.text.last, !".?!".contains(end),
               groups[groups.count - 1].reduce(0, { $0 + $1.text.count }) < 200 {
                groups[groups.count - 1].append(word)
            } else {
                groups.append([word])
            }
        }
        let phrases: [Phrase] = groups.compactMap { words in
            let text = words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !isNoise(text, promptWords: promptWords) else { return nil }
            // Q-1: an invented "Alex Weber:" at the start of a phrase, not real speech.
            let stripped = VocabularyPrompt.stripInventedLabels(text, promptWords: promptWords)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !stripped.isEmpty else { return nil }
            // Drop the label's words too: SpeakerAssignment.split rebuilds the
            // text from them when a phrase spans two voices. Phrases break at
            // every sentence end, so a label can only lead the phrase.
            var kept = words
            if stripped != text.trimmingCharacters(in: .whitespacesAndNewlines),
               let colon = kept.prefix(3).firstIndex(where: { $0.text.trimmingCharacters(in: .whitespaces).hasSuffix(":") }) {
                kept.removeFirst(colon + 1)
            }
            guard !kept.isEmpty else { return nil }
            return Phrase(turn: Turn(start: kept[0].start, end: kept[kept.count - 1].end, speaker: speaker, text: stripped),
                          words: kept)
        }
        return (phrases, output.result?.language)
    }

    /// Whisper marks non-speech as e.g. "[BLANK_AUDIO]", "(music)" or "*laughs*".
    /// On noise it can also repeat its initial prompt (R1-3).
    private static func isNoise(_ text: String, promptWords: Set<String> = []) -> Bool {
        let pairs: [(Character, Character)] = [("[", "]"), ("(", ")"), ("*", "*")]
        return pairs.contains { text.first == $0.0 && text.last == $0.1 }
            || VocabularyPrompt.isEcho(text, promptWords: promptWords)
    }
}

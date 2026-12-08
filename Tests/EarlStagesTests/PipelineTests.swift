import AVFoundation
import Foundation
import Testing
@testable import EarlAudio
@testable import EarlCore
@testable import EarlStages

/// The offline pipeline with stand-in engines: what it asks a recognizer and
/// a speaker separator, and what it does with the answers.
struct PipelineTests {
    final class FakeRecognizer: SpeechRecognizer, @unchecked Sendable {
        let lock = NSLock()
        var calls: [(speaker: String, wordLevel: Bool)] = []
        var ready = true
        var language: String?
        let script: [String: (text: String, start: Double, end: Double)]
        /// Set for an engine that tells voices apart itself.
        let speakers: Diarization?

        init(script: [String: (text: String, start: Double, end: Double)], language: String? = nil, speakers: Diarization? = nil) {
            self.script = script
            self.language = language
            self.speakers = speakers
        }

        var name: String { "Fake" }
        var traits: RecognizerTraits {
            RecognizerTraits(takesVocabulary: false, findsLanguage: true, alwaysWordLevel: false, runsOn: "test", findsSpeakers: speakers != nil)
        }
        var isReady: Bool { ready }
        var notReadyMessage: String { "The fake model is missing." }
        func prepare(log: URL) async throws {}

        func recognize(_ audio: URL, track: String, speaker: String, wordLevel: Bool, context: RecognitionContext,
                       onEvent: @escaping @MainActor (PipelineEvent) -> Void) async throws -> RecognizedTrack {
            lock.withLock { calls.append((speaker, wordLevel)) }
            guard let line = script[speaker] else { return RecognizedTrack(phrases: [], language: language) }
            let words = line.text.split(separator: " ").enumerated().map { i, w in
                let step = (line.end - line.start) / Double(line.text.split(separator: " ").count)
                return TimedWord(text: " " + w, start: line.start + Double(i) * step, end: line.start + Double(i + 1) * step)
            }
            let turn = Turn(start: line.start, end: line.end, speaker: speaker, text: line.text)
            return RecognizedTrack(phrases: [Phrase(turn: turn, words: wordLevel ? words : [])], language: language, speakers: speakers)
        }
    }

    final class FakeSeparator: SpeakerSeparator, @unchecked Sendable {
        let lock = NSLock()
        var calls: [URL] = []
        var name: String { "Fake voices" }
        var isReady: Bool { true }
        func separate(_ audio: URL) async throws -> Diarization {
            lock.withLock { calls.append(audio) }
            return Diarization(segments: [(0, 10, 0)], speakers: [(0, [0.1, 0.2], 10)])
        }
    }

    static let them = (text: "Anna moves the review to Friday.", start: 0.5, end: 2.0)
    static let me = (text: "Ben sends the draft on Monday.", start: 3.0, end: 4.5)

    /// A meeting folder with 16 kHz tracks: a quiet tone, or silence.
    static func folder(system: Float? = 0.3, mic: Float? = 0.3) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, amplitude) in [("system", system), ("mic", mic)] {
            guard let amplitude else { continue }
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                           AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
            let file = try AVAudioFile(forWriting: dir.appendingPathComponent("\(name)-16k.wav"), settings: settings)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16000 * 5))
            buffer.frameLength = 16000 * 5
            for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = Float(sin(Double(i) * 0.3)) * amplitude }
            try file.write(from: buffer)
        }
        return dir
    }

    @Test func pipelineCallsTheRecognizerPerTrack() async throws {
        let recognizer = FakeRecognizer(script: ["Them": Self.them, "Me": Self.me])
        var pipeline = Pipeline(recognizer: recognizer, separator: nil, language: "en")
        pipeline.usedSpeakers = false
        let output = try await pipeline.transcribe(folder: try Self.folder()) { _ in }
        #expect(recognizer.calls.map(\.speaker) == ["Them", "Me"])
        #expect(recognizer.calls.map(\.wordLevel) == [false, true])
        #expect(output.turns.map(\.text) == [Self.them.text, Self.me.text])
    }

    @Test func notReadyRecognizerFailsWithItsMessage() async throws {
        let recognizer = FakeRecognizer(script: [:])
        recognizer.ready = false
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-empty-\(UUID().uuidString)")
        let pipeline = Pipeline(recognizer: recognizer, separator: nil, language: "en")
        let error = await #expect(throws: PipelineError.self) {
            _ = try await pipeline.transcribe(folder: empty) { _ in }
        }
        #expect(error?.localizedDescription == "The fake model is missing.")
        #expect(recognizer.calls.isEmpty)
    }

    @Test func recognizerLanguageWinsWhenAuto() async throws {
        let recognizer = FakeRecognizer(script: ["Them": Self.them], language: "de")
        var pipeline = Pipeline(recognizer: recognizer, separator: nil, language: "auto")
        pipeline.usedSpeakers = false
        let output = try await pipeline.transcribe(folder: try Self.folder(mic: nil)) { _ in }
        #expect(output.language == "de")
    }

    @Test func silentCallTrackSkipsTheSeparator() async throws {
        let recognizer = FakeRecognizer(script: ["Me": Self.me])
        let separator = FakeSeparator()
        var pipeline = Pipeline(recognizer: recognizer, separator: separator, language: "en")
        pipeline.usedSpeakers = false
        let output = try await pipeline.transcribe(folder: try Self.folder(system: 0)) { _ in }
        #expect(separator.calls.isEmpty)
        #expect(output.speakerNote == SilentTrack.note)
    }

    @Test func recognizerThatFindsSpeakersReplacesTheSeparator() async throws {
        let voices = Diarization(segments: [(0, 10, 3)], speakers: [(3, [0.4, 0.5], 10)])
        let recognizer = FakeRecognizer(script: ["Them": Self.them], speakers: voices)
        let separator = FakeSeparator()
        var pipeline = Pipeline(recognizer: recognizer, separator: separator, language: "en")
        pipeline.usedSpeakers = false
        let output = try await pipeline.transcribe(folder: try Self.folder(mic: nil)) { _ in }
        #expect(separator.calls.isEmpty)
        #expect(recognizer.calls.map(\.wordLevel) == [true])
        #expect(output.turns.first?.speakerID != nil)
        #expect(output.speakerModel == "Fake")
    }

    @Test func recognizerSpeakersAreIgnoredWhenSeparationIsOff() async throws {
        let voices = Diarization(segments: [(0, 10, 3)], speakers: [(3, [0.4, 0.5], 10)])
        let recognizer = FakeRecognizer(script: ["Them": Self.them], speakers: voices)
        var pipeline = Pipeline(recognizer: recognizer, separator: nil, language: "en")
        pipeline.usedSpeakers = false
        let output = try await pipeline.transcribe(folder: try Self.folder(mic: nil)) { _ in }
        #expect(output.turns.first?.speakerID == nil)
        #expect(output.speakerModel == nil)
    }
}

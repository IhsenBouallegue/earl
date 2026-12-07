import Foundation
import Testing
@testable import Earl
@testable import EarlCore

/// Parakeet Ultra's pieces that run without the model: the mic gate, the
/// phrases and the language guess.
struct ParakeetTests {
    @Test func engineNamesRoundTrip() {
        #expect(TranscriptionEngine(rawValue: "parakeetUltra") == .parakeetUltra)
        #expect(TranscriptionEngine(rawValue: "whisper") == .whisper)
        #expect(TranscriptionEngine(rawValue: "something else") == nil)
    }

    @Test func micGateNames() {
        #expect(ParakeetEngine.MicGate("vad") == .vad)
        #expect(ParakeetEngine.MicGate("level") == .level)
        #expect(ParakeetEngine.MicGate("vad+level") == .app)
        #expect(ParakeetEngine.MicGate("") == nil)
    }

    /// The wearer at about -24 dB, the call leaking into the headset at about
    /// -66 dB: the leak goes, the wearer and a quieter reply of theirs stay.
    @Test func levelGateDropsTheLeakingCallAndKeepsTheWearer() {
        func tone(_ amplitude: Float, seconds: Int) -> [Float] {
            (0..<(seconds * 16000)).map { Float(sin(Double($0) * 0.3)) * amplitude }
        }
        let wearer = tone(0.09, seconds: 4) // ≈ -24 dB
        let leak = tone(0.0007, seconds: 3) // ≈ -66 dB
        let quieterReply = tone(0.03, seconds: 1) // ≈ -33 dB
        let samples = wearer + leak + quieterReply + leak
        var regions: [Range<Int>] = []
        var start = 0
        for part in [wearer, leak, quieterReply, leak] {
            regions.append(start..<start + part.count)
            start += part.count
        }
        let kept = ParakeetEngine.loudRegions(regions, of: samples)
        #expect(kept == [regions[0], regions[2]])
    }

    @Test func levelGateOnSilenceKeepsNothingLoud() {
        #expect(ParakeetEngine.loudRegions([], of: []).isEmpty)
    }

    @Test func phrasesBreakAtPausesAndSentenceEnds() {
        let words = [
            TimedWord(text: " Guten", start: 0, end: 0.3), TimedWord(text: " Morgen.", start: 0.35, end: 0.8),
            TimedWord(text: " Wie", start: 0.9, end: 1.0), TimedWord(text: " geht's", start: 1.05, end: 1.4),
            TimedWord(text: " gut", start: 3.0, end: 3.3),
        ]
        let phrases = ParakeetEngine.phrases(words, speaker: "Me")
        #expect(phrases.map(\.turn.text) == ["Guten Morgen.", "Wie geht's", "gut"])
        #expect(phrases[1].turn.start == 0.9)
        #expect(phrases.allSatisfy { $0.turn.speaker == "Me" })
    }

    @Test func languageIsGuessedFromTheText() {
        #expect(ParakeetEngine.language(of: "Wir haben drei Kandidaten in der letzten Runde für die Stelle.") == "de")
        #expect(ParakeetEngine.language(of: "There are fewer meeting rooms, so we need a booking system.") == "en")
    }
}

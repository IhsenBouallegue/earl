import Foundation
import Testing
@testable import EarlCore
@testable import EarlStages

/// L-1: live words into the chat band's turns.
struct LiveCaptionsTests {
    /// Says its script: a word comes back once the track has been fed past its end.
    final class ScriptedRecognizer: LiveRecognizing, @unchecked Sendable {
        let lock = NSLock()
        var script: [TimedWord]
        var delay: Double
        private(set) var fed = 0
        private(set) var resets = 0
        private var returned = 0

        init(_ script: [TimedWord] = [], delay: Double = 0) {
            self.script = script
            self.delay = delay
        }

        func feed(_ samples: [Float]) async throws -> [TimedWord] {
            if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
            return lock.withLock {
                fed += samples.count
                let now = Double(fed) / 16000
                let ready = script[returned...].prefix { $0.end <= now }
                returned += ready.count
                return Array(ready)
            }
        }

        func reset() async { lock.withLock { resets += 1 } }
        func pending() async -> [TimedWord] { [] }
    }

    /// "Anna moves the review to Friday." from `start`, a word every 0.4 s.
    static func sentence(at start: Double) -> [TimedWord] {
        "Anna moves the review to Friday.".split(separator: " ").enumerated().map { i, w in
            TimedWord(text: String(w), start: start + Double(i) * 0.4, end: start + Double(i) * 0.4 + 0.3)
        }
    }

    static let slice = [Float](repeating: 0, count: 1600) // 0.1 s

    /// One 0.1 s slice at a time, each handled before the next, like the 10 Hz tick with a fast model.
    static func feed(_ c: LiveCaptioner, seconds: Double, from start: Double = 0) async {
        for i in 0..<Int((seconds * 10).rounded()) {
            c.feed(system: slice, mic: slice, at: start + Double(i) / 10)
            await c.idle()
        }
    }

    @Test func wordsLandInTheTurnThatCoversThem() async {
        let them = ScriptedRecognizer(Self.sentence(at: 1))
        let me = ScriptedRecognizer(Self.sentence(at: 5).map { TimedWord(text: $0.text.lowercased(), start: $0.start, end: $0.end) })
        let c = LiveCaptioner(them: them, me: me)
        await Self.feed(c, seconds: 8)
        let turns = [LiveTurn(id: 0, voice: 0, start: 0.8, end: 3.4), LiveTurn(id: 1, voice: -1, start: 4.8, end: 7.4)]
        let words = c.words
        let filled = LiveCaptioner.caption(turns, them: words.them, me: words.me)
        #expect(filled.map(\.text) == ["Anna moves the review to Friday.", "anna moves the review to friday."])
    }

    @Test func micWordsOutsideYourTurnsAreDropped() async {
        // The mic hears the call (echo) while Them has the floor: no turn of yours, no text of yours.
        let c = LiveCaptioner(them: ScriptedRecognizer(Self.sentence(at: 1)), me: ScriptedRecognizer(Self.sentence(at: 1)))
        await Self.feed(c, seconds: 4)
        let turns = [LiveTurn(id: 0, voice: 2, start: 0.8, end: 3.4)]
        let words = c.words
        let filled = LiveCaptioner.caption(turns, them: words.them, me: words.me)
        #expect(filled.count == 1)
        #expect(filled[0].text == "Anna moves the review to Friday.")
    }

    @Test func silentCallTrackGivesNoThemText() async {
        let c = LiveCaptioner(them: ScriptedRecognizer([]), me: nil)
        await Self.feed(c, seconds: 3)
        let words = c.words
        let filled = LiveCaptioner.caption([LiveTurn(id: 0, voice: 0, start: 0, end: 3)], them: words.them, me: words.me)
        #expect(filled[0].text == "")
    }

    @Test func storeStaysBounded() {
        var store = LiveWords()
        for i in 0..<18_000 { // 2 h of a word every 0.4 s
            store.add([TimedWord(text: "word", start: Double(i) * 0.4, end: Double(i) * 0.4 + 0.3)])
        }
        #expect(store.count == store.limit)
        #expect(store.text(from: 7199, to: 7200).isEmpty == false)
    }

    @Test func turnKeepsItsTextOnceTheStoreMovesOn() {
        var store = LiveWords(limit: 3)
        store.add(Self.sentence(at: 0))
        let turn = LiveTurn(id: 0, voice: 0, start: 0, end: 2.5)
        var earlier = turn
        earlier.text = "Anna moves the review to Friday."
        let filled = LiveCaptioner.caption([turn], them: store, me: LiveWords(), previous: [earlier])
        #expect(filled[0].text == "Anna moves the review to Friday.")
    }

    @Test func quietTrackResets() async {
        let them = ScriptedRecognizer(Self.sentence(at: 0.5))
        let c = LiveCaptioner(them: them, me: nil)
        await Self.feed(c, seconds: 7) // last word ends at 2.8 s; 3 s of quiet after it
        #expect(them.resets == 1)
        await Self.feed(c, seconds: 3) // still quiet: no second reset without new words
        #expect(them.resets == 1)
    }

    @Test func slowRecognizerDropsSlicesNotTheRecording() async {
        let c = LiveCaptioner(them: ScriptedRecognizer(delay: 1), me: nil)
        c.feed(system: Self.slice, mic: Self.slice, at: 0)
        try? await Task.sleep(for: .milliseconds(100)) // the recognizer is now busy for a second
        let began = Date()
        for i in 0..<50 { c.feed(system: Self.slice, mic: Self.slice, at: 0.1 + Double(i) / 10) } // 5 s while it works
        #expect(Date().timeIntervalSince(began) < 0.5)
        #expect(c.drops == 50 * 1600 - Int(LiveCaptioner.maxBehind * 16000))
    }

    /// The models load while the call already records: words keep the call's clock.
    @Test func captionerAttachedLateKeepsTheCallsClock() async {
        let c = LiveCaptioner(them: ScriptedRecognizer(Self.sentence(at: 1)), me: nil)
        await Self.feed(c, seconds: 4, from: 30)
        let words = c.words
        let filled = LiveCaptioner.caption([LiveTurn(id: 0, voice: 0, start: 30.8, end: 33.4)], them: words.them, me: words.me)
        #expect(filled[0].text == "Anna moves the review to Friday.")
    }
}

import EarlCore
import Foundation

// L-1: the live transcript's words, per track, and how they reach the chat
// band's turns. A caption only: nothing here is saved.

/// The latest words of one track, oldest first.
package struct LiveWords: Sendable {
    /// About 15 minutes of speech; a turn that falls out keeps the text it had.
    package var limit = 2000
    package private(set) var words: [TimedWord] = []

    package init(limit: Int = 2000) { self.limit = limit }

    package var count: Int { words.count }

    package mutating func add(_ new: [TimedWord]) {
        words += new
        if words.count > limit { words.removeFirst(words.count - limit) }
    }

    /// The words whose middle falls in `start...end`, joined with spaces.
    package func text(from start: Double, to end: Double) -> String {
        words.filter { (start...end).contains(($0.start + $0.end) / 2) }
            .map { $0.text.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// Runs a live recognizer per track without ever holding up the recording:
/// `feed` only queues samples; one task per track drains the queue. When a
/// recognizer falls more than `maxBehind` seconds behind, the oldest queued
/// audio is dropped (counted in `drops`). After `resetAfter` seconds without a
/// word, the track's stream starts fresh.
package final class LiveCaptioner: @unchecked Sendable {
    package static let maxBehind = 3.0
    package static let resetAfter = 3.0

    private final class Track {
        let recognizer: (any LiveRecognizing)?
        var queued: [Float] = []
        var busy = false
        /// Call time of this track's first sample: the models load while
        /// the call already records.
        var origin: Double?
        /// Samples handed to the recognizer, and dropped before it saw them.
        var fed = 0
        var dropped = 0
        var lastWordEnd = 0.0
        var saidSinceReset = false
        /// The recognizer threw; this track stops captioning.
        var failed = false
        var words = LiveWords()

        init(_ recognizer: (any LiveRecognizing)?) { self.recognizer = recognizer }
    }

    private let lock = NSLock()
    private let them: Track
    private let me: Track
    private var _drops = 0
    private var _resets = 0
    private var _failure: String?

    package init(them: (any LiveRecognizing)?, me: (any LiveRecognizing)?) {
        self.them = Track(them)
        self.me = Track(me)
    }

    package var words: (them: LiveWords, me: LiveWords) { lock.withLock { (them.words, me.words) } }
    /// Samples dropped because a recognizer fell behind.
    package var drops: Int { lock.withLock { _drops } }
    package var resets: Int { lock.withLock { _resets } }
    /// The first error a recognizer threw; that track stops captioning.
    package var failure: String? { lock.withLock { _failure } }

    /// Queues 16 kHz samples for each track; returns at once. `time` is the
    /// call time of the slices' first sample (the live tracker's clock).
    package func feed(system: [Float], mic: [Float], at time: Double) {
        enqueue(system, on: them, at: time)
        enqueue(mic, on: me, at: time)
    }

    /// Waits until both tracks have caught up with what was fed (tests, the end of a recording).
    package func idle() async {
        while lock.withLock({ them.busy || me.busy }) { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func enqueue(_ samples: [Float], on track: Track, at time: Double) {
        guard track.recognizer != nil, !samples.isEmpty else { return }
        let start: Bool = lock.withLock {
            guard !track.failed else { return false }
            if track.origin == nil { track.origin = time }
            track.queued += samples
            let over = track.queued.count - Int(Self.maxBehind * 16000)
            if over > 0 {
                track.queued.removeFirst(over)
                track.dropped += over
                _drops += over
            }
            guard !track.busy else { return false }
            track.busy = true
            return true
        }
        if start { Task.detached(priority: .utility) { await self.drain(track) } }
    }

    private func drain(_ track: Track) async {
        guard let recognizer = track.recognizer else { return }
        while true {
            // Where the recognizer's clock sits on the call's: the first
            // sample's call time plus what was dropped before this chunk.
            let taken: (chunk: [Float], shift: Double)? = lock.withLock {
                guard !track.queued.isEmpty else {
                    track.busy = false
                    return nil
                }
                defer { track.queued = [] }
                return (track.queued, (track.origin ?? 0) + Double(track.dropped) / 16000)
            }
            guard let (chunk, shift) = taken else { return }
            let words: [TimedWord]
            do {
                words = try await recognizer.feed(chunk)
            } catch {
                lock.withLock {
                    _failure = _failure ?? error.localizedDescription
                    track.failed = true
                    track.queued = []
                    track.busy = false
                }
                return
            }
            let reset: Bool = lock.withLock {
                track.fed += chunk.count
                track.words.add(words.map { TimedWord(text: $0.text, start: $0.start + shift, end: $0.end + shift) })
                if let last = words.last { track.lastWordEnd = last.end + shift; track.saidSinceReset = true }
                let now = (track.origin ?? 0) + Double(track.fed + track.dropped) / 16000
                guard track.saidSinceReset, now - track.lastWordEnd > Self.resetAfter else { return false }
                track.saidSinceReset = false
                _resets += 1
                return true
            }
            if reset {
                let held = await recognizer.pending()
                await recognizer.reset()
                lock.withLock {
                    track.words.add(held.map { TimedWord(text: $0.text, start: $0.start + shift, end: $0.end + shift) })
                }
            }
        }
    }

    /// The turns with their words: call turns from the call track, yours
    /// from the mic. A turn never loses words it showed before (`previous`),
    /// for when its oldest words have left the store.
    package static func caption(_ turns: [LiveTurn], them: LiveWords, me: LiveWords, previous: [LiveTurn] = []) -> [LiveTurn] {
        let before = Dictionary(previous.map { ($0.id, $0.text) }, uniquingKeysWith: { _, last in last })
        return turns.map { turn in
            var turn = turn
            let text = (turn.isMe ? me : them).text(from: turn.start, to: turn.end)
            let old = before[turn.id] ?? ""
            turn.text = Self.wordCount(text) >= Self.wordCount(old) ? text : old
            return turn
        }
    }

    private static func wordCount(_ s: String) -> Int { s.split(separator: " ").count }
}

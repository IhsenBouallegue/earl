import EarlCore
import Foundation

/// L-1: words as they are spoken, for the chat band while a call records.
/// One instance per track. Nothing it returns is kept after the call.
/// One caller at a time: `feed`, `reset` and `pending` never overlap
/// (`LiveCaptioner` runs one drain per track).
package protocol LiveRecognizing: AnyObject, Sendable {
    /// Feeds the next samples (16 kHz mono) and returns the words that became
    /// final since the last call, timed in seconds of the track.
    func feed(_ samples: [Float]) async throws -> [TimedWord]
    /// Starts a fresh stream at the current track position (after a quiet
    /// stretch), re-applying the language setting.
    func reset() async
    /// Words held back by `feed` (the last one may still grow), taken before
    /// a reset so it isn't lost.
    func pending() async -> [TimedWord]
}

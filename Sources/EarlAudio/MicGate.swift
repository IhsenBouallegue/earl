import Foundation

/// What the mic keeps before a recognizer hears it. Whisper runs with Silero
/// VAD; Parakeet would otherwise get the raw mic, and on a headset turns the
/// call leaking into it, about 40 dB under the wearer's voice, into made-up
/// words.
package struct MicGate: OptionSet {
    package let rawValue: Int
    /// Speech regions only (Silero's, passed in by the caller).
    package static let vad = MicGate(rawValue: 1)
    /// Drops regions more than 25 dB under the track's loud speech.
    package static let level = MicGate(rawValue: 2)
    package static let app: MicGate = [.vad, .level]

    /// `vad`, `level` or `vad+level`, as the evaluation's environment names it.
    package init?(_ name: String) {
        var gate: MicGate = []
        if name.contains("vad") { gate.insert(.vad) }
        if name.contains("level") { gate.insert(.level) }
        if gate.isEmpty { return nil }
        self = gate
    }

    package init(rawValue: Int) { self.rawValue = rawValue }

    /// A 16 kHz track's speech regions as sample ranges.
    package typealias SpeechRegions = (_ samples: [Float]) async throws -> [Range<Int>]

    /// Silences what the gate drops, so timings stay those of the track.
    /// `speech` is only called with `.vad`; without it the track is cut into
    /// one-second regions.
    package static func apply(_ gate: MicGate, samples: [Float], speech: SpeechRegions) async throws -> [Float] {
        let rate = 16000
        var regions: [Range<Int>]
        if gate.contains(.vad) {
            regions = try await speech(samples)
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
    package static func loudRegions(_ regions: [Range<Int>], of samples: [Float], margin: Double = 25) -> [Range<Int>] {
        guard !regions.isEmpty else { return [] }
        let levels = regions.map { r -> Double in
            var sum = 0.0
            for i in r { sum += Double(samples[i] * samples[i]) }
            return 10 * log10(max(sum / Double(r.count), 1e-12))
        }
        let loud = levels.sorted()[Int(Double(levels.count - 1) * 0.9)]
        return zip(regions, levels).filter { $0.1 > loud - margin }.map(\.0)
    }
}

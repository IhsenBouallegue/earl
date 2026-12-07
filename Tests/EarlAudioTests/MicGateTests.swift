import Foundation
import Testing
@testable import EarlAudio

/// The mic gate: which parts of the wearer's track a recognizer hears.
struct MicGateTests {
    static func tone(_ amplitude: Float, seconds: Int) -> [Float] {
        (0..<(seconds * 16000)).map { Float(sin(Double($0) * 0.3)) * amplitude }
    }

    @Test func micGateNames() {
        #expect(MicGate("vad") == .vad)
        #expect(MicGate("level") == .level)
        #expect(MicGate("vad+level") == .app)
        #expect(MicGate("") == nil)
    }

    @Test func levelGateDropsTheLeakingCallAndKeepsTheWearer() {
        let wearer = Self.tone(0.09, seconds: 4) // ≈ -24 dB
        let leak = Self.tone(0.0007, seconds: 3) // ≈ -66 dB
        let quieterReply = Self.tone(0.03, seconds: 1) // ≈ -33 dB
        let samples = wearer + leak + quieterReply + leak
        var regions: [Range<Int>] = []
        var start = 0
        for part in [wearer, leak, quieterReply, leak] {
            regions.append(start..<start + part.count)
            start += part.count
        }
        let kept = MicGate.loudRegions(regions, of: samples)
        #expect(kept == [regions[0], regions[2]])
    }

    @Test func levelGateOnSilenceKeepsNothingLoud() {
        #expect(MicGate.loudRegions([], of: []).isEmpty)
    }

    /// The VAD's speech regions come from outside (Silero lives in EarlFluid),
    /// so EarlAudio needs no model.
    @Test func levelGateUsesInjectedSpeechRegions() async throws {
        // Four seconds of the wearer as four regions, then the leak: the loud
        // level is the 90th-percentile region, so it needs a few of them.
        let wearer = Self.tone(0.09, seconds: 4)
        let leak = Self.tone(0.0007, seconds: 2)
        let samples = wearer + leak
        let regions = (0..<4).map { $0 * 16000..<($0 + 1) * 16000 } + [wearer.count..<samples.count]
        let out = try await MicGate.apply([.vad, .level], samples: samples, speech: { _ in regions })
        #expect(out.count == samples.count)
        #expect(Array(out[0..<wearer.count]) == wearer)
        #expect(out[wearer.count...].allSatisfy { $0 == 0 })
    }
}

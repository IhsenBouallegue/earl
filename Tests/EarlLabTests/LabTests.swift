import Foundation
import Testing
@testable import EarlTestKit
@testable import earl_lab

struct LabTests {
    static func row(_ engine: String, lost: Double) -> Scorecard.Row {
        Scorecard.Row(meeting: "realistic-1", engine: engine, wordsLost: lost, lostInOverlaps: nil, rightSpeaker: 0.95,
                      wallSeconds: 10, cpuSeconds: 20, peakMB: 900)
    }

    @Test func scorecardPrintsDefaultFirst() {
        let card = Scorecard(step: "asr", engine: "ultra,whisper", set: "synthetic",
                             rows: [Self.row("ultra", lost: 0.062), Self.row("whisper", lost: 0.034)])
        let lines = card.markdown(defaultEngine: "whisper").split(separator: "\n").filter { $0.hasPrefix("| realistic") }
        #expect(lines.count == 2)
        #expect(lines.first?.contains("whisper") == true)
        #expect(lines.first?.contains("3.4 %") == true)
    }

    @Test func paramsReachTheAdapter() throws {
        let options = try LabOptions.parse(["asr", "whisper,ultra:fast", "--param", "threshold=0.7", "--param", "mic-gate=vad+level",
                                            "--presets", "realistic,mixed", "--seeds", "1,2"])
        #expect(options.step == .asr)
        #expect(options.engines == [EngineChoice(name: "whisper"), EngineChoice(name: "ultra", variant: "fast")])
        #expect(options.params == ["threshold": "0.7", "mic-gate": "vad+level"])
        #expect(options.presets == ["realistic", "mixed"])
        #expect(options.seeds == [1, 2])
        #expect(throws: LabError.self) { try LabOptions.parse(["asr", "whisper", "--param", "threshold"]) }
        #expect(throws: LabError.self) { try LabOptions.parse(["dance", "whisper"]) }
    }

    @Test func labOutputIsOutsideTheRepo() {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = Scorecard.outputURL(step: .asr, date: Date(timeIntervalSince1970: 0))
        #expect(!url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/"))
        #expect(url.path.contains("/Library/Application Support/Earl/lab/"))
        #expect(url.lastPathComponent.hasSuffix("-asr.json"))
    }

    /// The peak is this run's, not the process's highest so far.
    @Test func peakMemoryIsPerRun() async {
        // Mapped and unmapped by hand: malloc would keep a freed block around.
        let (_, _, _, big) = await Usage.measure {
            let size = 400 << 20
            let block = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0)!
            for i in stride(from: 0, to: size, by: 4096) { block.storeBytes(of: 1, toByteOffset: i, as: UInt8.self) }
            try? await Task.sleep(for: .milliseconds(300))
            munmap(block, size)
        }
        let (_, _, _, small) = await Usage.measure { try? await Task.sleep(for: .milliseconds(300)) }
        #expect(big > 400)
        #expect(small < big - 300)
    }

    /// The mixed preset's English-only speaker, scored on their own (the
    /// code-switching comparison in docs/benchmarks.md).
    @Test func englishSpeakerScoredAlone() {
        typealias T = SyntheticTruth
        let truth = T(preset: "mixed", seed: 1, duration: 20,
                      speakers: [T.Speaker(id: "a", voice: "Anna", name: "Anna", track: "Them", gainDb: 0, rate: 180),
                                 T.Speaker(id: "d", voice: "Daniel", name: "Daniel", track: "Them", gainDb: 0, rate: 180)],
                      utterances: [T.Utterance(speaker: "a", track: "Them", start: 0, end: 4, text: "eins zwei drei vier", kind: .turn),
                                   T.Utterance(speaker: "d", track: "Them", start: 6, end: 10, text: "one two three four", kind: .turn)],
                      overlaps: [], echo: [], degradations: T.Degradations())
        let segments = [SyntheticScore.Segment(start: 0, end: 4, track: "Them", speaker: "S1", text: "eins zwei drei vier"),
                        SyntheticScore.Segment(start: 6, end: 10, track: "Them", speaker: "S2", text: "one two")]
        #expect(Steps.englishLost(truth, segments) == 0.5)
        var german = truth
        german.speakers.removeLast()
        #expect(Steps.englishLost(german, segments) == nil)
    }

    /// L-1: the live step's scoring, without a model.
    @Test func liveScoring() {
        #expect(LiveScore.recall(live: "Hello, hello world", reference: "hello world hello again") == 0.75)
        #expect(LiveScore.recall(live: "anything", reference: "") == 0)
        #expect(LiveScore.englishShare("Wir haben das Budget nicht. We will send the list to the team tomorrow.") == 0.5)
        #expect(LiveScore.percentile([3, 1, 2, 4, 5], 0.5) == 3)
        #expect(LiveScore.percentile([], 0.95) == nil)
    }
}

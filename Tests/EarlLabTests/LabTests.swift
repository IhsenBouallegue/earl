import Foundation
import Testing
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
}

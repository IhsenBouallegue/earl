import Foundation
import Testing
@testable import EarlCore
@testable import EarlWhisper

struct WhisperRecognizerTests {
    /// Without speaker separation, "Them" is read as whole segments, not
    /// words; that path has to keep giving turns.
    @Test func whisperWithoutWordsStillGivesTurns() throws {
        let json = """
        {"result": {"language": "en"}, "transcription": [
          {"offsets": {"from": 0, "to": 1500}, "text": " Anna moves the review to Friday."},
          {"offsets": {"from": 2000, "to": 3500}, "text": " Ben sends the draft on Monday."}]}
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("whisper-\(UUID().uuidString).json")
        try json.write(to: url, atomically: true, encoding: .utf8)
        let parsed = try WhisperRecognizer.parse(url, speaker: "Them")
        #expect(parsed.turns.map(\.text) == ["Anna moves the review to Friday.", "Ben sends the draft on Monday."])
        #expect(parsed.turns.map(\.start) == [0, 2])
        #expect(parsed.language == "en")
    }
}

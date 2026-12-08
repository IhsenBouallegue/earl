import Testing
@testable import Earl
@testable import EarlStages

/// L-1: a live turn's bubble holds what was said, or dots without it.
struct LiveTurnRowTests {
    static func turn(_ text: String, seconds: Double = 14) -> LiveTurn {
        var t = LiveTurn(id: 0, voice: 1, start: 0, end: seconds)
        t.text = text
        return t
    }

    @Test func bubbleShowsTextWhenThereIsSome() {
        #expect(LiveTurnRow.content(for: Self.turn("Anna moves the review to Friday.")) == .text("Anna moves the review to Friday."))
        let long = Array(repeating: "Ben sends the draft on Monday.", count: 10).joined(separator: " ")
        guard case .text(let shown) = LiveTurnRow.content(for: Self.turn(long)) else { Issue.record("no text"); return }
        #expect(shown.hasPrefix("…"))
        #expect(shown.count <= LiveTurnRow.maxCharacters + 1)
        #expect(shown.hasSuffix("on Monday."))
        // Cut at a word: what follows the ellipsis is a whole word of the original.
        let first = shown.dropFirst().split(separator: " ").first.map(String.init) ?? ""
        #expect(["Ben", "sends", "the", "draft", "on", "Monday."].contains(first))
    }

    @Test func noModelMeansDots() {
        #expect(LiveTurnRow.content(for: Self.turn("", seconds: 14)) == .dots(2))
    }
}

import Testing
@testable import EarlCore

/// E-1: the vocabulary prompt lives in EarlCore and takes its terms as an
/// argument; it never reads the user's settings itself.
struct VocabularyPromptTests {
    @Test func vocabularyPromptNeedsItsTerms() throws {
        let prompt = try #require(VocabularyPrompt.build(extraNames: ["Priya Raman"], vocabulary: ["Example AG"]))
        #expect(prompt.contains("Priya Raman"))
        #expect(prompt.contains("Example AG"))
    }
}

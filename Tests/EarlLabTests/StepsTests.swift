import Foundation
import Testing
@testable import EarlCore
@testable import earl_lab

/// E-1 Task 10: the scoring moved from the old evaluations gives what it gave there.
struct StepsTests {
    @Test func scriptsHandOutActionItemsBothWays() {
        var directions = Set<NotesScoring.Direction>()
        for preset in ["realistic", "german"] {
            for seed: UInt64 in [1, 2, 3] {
                let c = NotesScoring.makeCase(preset: preset, seed: seed, minutes: 6)
                #expect(c.expected.count >= 3)
                for e in c.expected { directions.insert(e.direction) }
            }
        }
        #expect(directions.contains(.meAsksThem))
        #expect(directions.contains(.themAsksMe))
    }

    /// NotesEvalTests.scoresOwnersAndRecall, unchanged.
    @Test func notesScoringIsUnchanged() {
        let c = NotesScoring.makeCase(preset: "german", seed: 1, minutes: 6)
        let first = c.expected[0]
        let right = c.names[first.owner]
        let wrong = c.names[(first.owner + 1) % c.names.count]
        let notes = """
            ## Summary
            - Wir haben über vieles gesprochen und die Entscheidung ist klar.

            ## Action items
            - [ ] \(right): \(first.task)
            - [ ] **\(wrong)**: something nobody asked for
            """
        let (s, _) = NotesScoring.score(notes, c)
        #expect(s.found == 1)
        #expect(s.rightOwner == 1)
        #expect(s.extra == 1)
        #expect(s.languageRight == 1)

        let swapped = notes.replacingOccurrences(of: "- [ ] \(right):", with: "- [ ] \(wrong):")
        #expect(NotesScoring.score(swapped, c).0.rightOwner == 0)
        #expect(NotesScoring.people(in: "Ich (Jan)", c) == [c.me])
        #expect(NotesScoring.people(in: "Speaker 2", c) == [1])
        #expect(NotesScoring.makeCase(preset: "requests", seed: 1, minutes: 6).expected.count == 5)
    }

    /// The series check reads "Since last time" as the front page does, to-dos aside.
    @Test func seriesReadsSinceLastTime() {
        let md = """
            ## Since last time
            - Patch list sent to the customer (done).
            - [ ] Tom: follow up
            ## Decisions
            - Freeze the API.
            """
        #expect(NotesSections.bullets(md, of: .since) == ["Patch list sent to the customer (done)."])
        #expect(NotesSections.isDone("Patch list sent (done)"))
        #expect(!NotesSections.isDone("Hiring plan not done yet"))
        #expect(SeriesCases.all.count == 3)
    }
}

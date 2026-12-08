import Foundation
import Testing
@testable import Earl
@testable import EarlCore
@testable import EarlLLM

// N-1: note lines carry the time they were said; Earl checks it against the
// transcript once and keeps only times the words support.
struct NotesGroundingTests {
    static let turns = [
        Turn(start: 10, end: 40, speaker: "Them", text: "Let's go through the warehouse rollout, starting with the scanners.", speakerID: "S1"),
        Turn(start: 41, end: 80, speaker: "Them", text: "The scanners arrived, but the firmware is two versions behind. I can update them this week.", speakerID: "S3"),
        Turn(start: 81, end: 120, speaker: "Me", text: "Then we keep the pilot in Hall B and move Hall C to January."),
        Turn(start: 1200, end: 1260, speaker: "Them", text: "Training needs a date. I'd propose the second week of January, half days.", speakerID: "S4"),
    ]

    @Test func stampsSplitAndJoin() {
        #expect(NoteStamp.split("Ship it [01:21]").text == "Ship it")
        #expect(NoteStamp.split("Ship it [01:21]").seconds == 81)
        #expect(NoteStamp.split("Ship it [01:21].").text == "Ship it.")
        #expect(NoteStamp.split("[1:02:03] Long one").seconds == 3723)
        #expect(NoteStamp.split("Two times (00:41, 01:21)").seconds == 41)
        #expect(NoteStamp.split("Release 2.4 [notes]").seconds == nil)
        #expect(NoteStamp.join("Ship it", 81) == "Ship it [01:21]")
        #expect(NotesSections.bulletText("- [ ] Omar: Update firmware [00:41]") == "[ ] Omar: Update firmware")
        #expect(FrontPageNotes.bulletText("- Hall B stays the pilot [01:21]") == "Hall B stays the pilot")
    }

    @Test func rightTimeStays() {
        let out = NotesGrounding.ground("## Decisions\n- Keep the pilot in Hall B [01:21]", turns: Self.turns)
        #expect(out == "## Decisions\n- Keep the pilot in Hall B [01:21]")
    }

    @Test func wrongTimeMovesToWhereItWasSaid() {
        // Said at 20:00, cited at 05:00: moved to the turn that says it.
        let out = NotesGrounding.ground("## Decisions\n- Training in half days, second week of January [05:00]", turns: Self.turns)
        #expect(out.hasSuffix("[20:00]"))
    }

    @Test func madeUpLineLosesItsTime() {
        let out = NotesGrounding.ground("## Decisions\n- The budget doubles next quarter [01:21]", turns: Self.turns)
        #expect(out == "## Decisions\n- The budget doubles next quarter")
    }

    @Test func lineWithoutTimeGetsOneWhenClearlySaid() {
        let out = NotesGrounding.ground("## Summary\n- The scanners' firmware is two versions behind", turns: Self.turns)
        #expect(out.hasSuffix("[00:41]"))
    }

    @Test func todosKeepCheckboxAndOwner() {
        let out = NotesGrounding.ground("## Action items\n- [ ] Omar: Update the scanner firmware this week [00:50]", turns: Self.turns)
        #expect(out == "## Action items\n- [ ] Omar: Update the scanner firmware this week [00:41]")
        let item = ActionItems.parse(out, meetingID: "m").first
        #expect(item?.owner == "Omar" && item?.text == "Update the scanner firmware this week" && item?.seconds == 41)
    }

    @Test func topicsSnapToTheirFirstTurnAndParse() {
        let md = "## Topics\n- [00:12] Scanners\n- [20:05] Training\n\n## Summary\n- x"
        let out = NotesGrounding.ground(md, turns: Self.turns)
        #expect(NotesGrounding.topics(out) == [NoteTopic(start: 10, title: "Scanners"), NoteTopic(start: 1200, title: "Training")])
        #expect(FrontPageNotes.parse(out, meetingID: "m").summary == ["x"]) // topics aren't summary lines
    }

    @Test func otherLanguageTrustsTimesOnATurn() {
        let out = NotesGrounding.ground("## Entscheidungen\n- Pilot bleibt in Halle B [01:25]", turns: Self.turns, trustTimes: true)
        #expect(out.hasSuffix("[01:21]"))
    }

    @Test func noTranscriptLeavesNotesAlone() {
        let md = "## Decisions\n- Keep the pilot [01:21]"
        #expect(NotesGrounding.ground(md, turns: []) == md)
    }

    @Test func editsKeepTheTime() {
        let summary = "## Decisions\n- Keep the pilot in Hall B [01:21]"
        let i = NotesEdit.lineIndex(of: "Keep the pilot in Hall B", in: summary)
        #expect(i == 1)
        #expect(NotesEdit.replacingText(ofLine: 1, in: summary, with: "Hall B stays the pilot")
            == "## Decisions\n- Hall B stays the pilot [01:21]")
    }

    @Test func pageKnowsWhenLinesWereSaid() {
        let notes = FrontPageNotes.parse("## Decisions\n- Keep the pilot [01:21]\n## Topics\n- [00:10] Scanners", meetingID: "m")
        #expect(notes.decisions == ["Keep the pilot"])
        #expect(notes.times["Keep the pilot"] == 81)
        #expect(notes.topics.map(\.title) == ["Scanners"])
    }
}

// N-1: the page sorts lines into the topics they were said in.
struct NoteLayoutTests {
    static let notes = FrontPageNotes.parse("""
        ## Summary
        - The gist. [00:05]
        - Scanners arrived with old firmware. [00:41]
        - Hall B stays the pilot for now. [19:00]
        ## Topics
        - [00:10] Scanners
        - [18:10] Halls
        - [40:00] Training
        ## Decisions
        - Hall B stays the pilot; go-live after the update. [19:41]
        - Order more scanners. [05:00]
        ## Open questions
        - Who supports the night shift?
        """, meetingID: "m")

    @Test func linesGoUnderTheirTopic() {
        let items = NoteLayout.items(Self.notes, skippingSummary: 1)
        let groups = NoteLayout.byTopic(items, topics: Self.notes.topics, duration: 3600, rest: "Also")
        #expect(groups.map(\.title) == ["Scanners", "Halls", "Also"]) // Training has no lines
        #expect(groups[0].items.map(\.text) == ["Scanners arrived with old firmware.", "Order more scanners."])
        #expect(groups[1].length == Double(40 * 60 - (18 * 60 + 10)))
        #expect(groups[2].items.map(\.kind) == [.open])
    }

    @Test func summaryRepeatingADecisionGoes() {
        let items = NoteLayout.items(Self.notes, skippingSummary: 1)
        let halls = NoteLayout.byTopic(items, topics: Self.notes.topics, duration: 3600, rest: "Also")[1]
        #expect(halls.items.map(\.kind) == [.decided]) // "Hall B stays the pilot for now." said once
    }

    @Test func withoutTopicsByKind() {
        let items = NoteLayout.items(Self.notes, skippingSummary: Self.notes.summary.count)
        let groups = NoteLayout.byKind(items, words: PageWords(language: "en"), kind: .general)
        #expect(groups.map(\.title) == ["Decided", "Still open"])
    }

    @Test func closeMarksMerge() {
        let marks: [MeetingStrip.Mark] = [.init(seconds: 100, kind: .todo, text: "a"), .init(seconds: 101, kind: .decided, text: "b"),
                                          .init(seconds: 2000, kind: .open, text: "c")]
        let merged = MeetingStrip.merged(marks, width: 600, duration: 3600)
        #expect(merged.map(\.kind) == [.decided, .open])
    }
}

struct NotesGroundingSynthesisTests {
    // A summary line drawn from several turns around its time keeps its time;
    // the same words with nothing said near that time don't.
    @Test func lineSummingUpSeveralTurns() {
        let turns = [
            Turn(start: 600, end: 630, speaker: "Them", text: "The webhook for the analysis is configured now.", speakerID: "S1"),
            Turn(start: 631, end: 660, speaker: "Them", text: "Authentication through the proxy failed, so it went into the overrides file.", speakerID: "S2"),
            Turn(start: 661, end: 700, speaker: "Me", text: "And the security group had to be opened by hand."),
            Turn(start: 3000, end: 3030, speaker: "Them", text: "Lunch is at noon.", speakerID: "S1"),
        ]
        let line = "- The webhook is configured; proxy authentication failed, so it went into the overrides file and the security group was opened by hand [10:40]"
        #expect(NotesGrounding.ground(line, turns: turns).hasSuffix("[10:31]"))
        let elsewhere = "- The webhook is configured; proxy authentication failed, so it went into the overrides file and the security group was opened by hand [50:00]"
        // Far from its time it still needs half its words in one turn: it lost its time there.
        #expect(!NotesGrounding.ground(elsewhere, turns: turns).hasSuffix("[50:00]"))
    }
}

// A real call guessed "Mm" and "Okay" as speakers' names.
struct FillerNamesTests {
    @Test func fillersAreNeverNames() {
        let speakers = [Speaker(id: "S1", track: "Them", embedding: [], seconds: 60),
                        Speaker(id: "S2", track: "Them", embedding: [], seconds: 60),
                        Speaker(id: "S3", track: "Them", embedding: [], seconds: 60)]
        let guesses = ["S1": SpeakerNameGuesser.Guess(name: "Okay", evidence: "x"),
                       "S2": SpeakerNameGuesser.Guess(name: "Mm", evidence: "x"),
                       "S3": SpeakerNameGuesser.Guess(name: "Dominik", evidence: "x")]
        let transcript = "[00:01] Them: Okay? Mm? Dominik, kannst du das machen?"
        let kept = SpeakerNameGuesser.accept(guesses, speakers: speakers, attendees: [], userName: nil, transcript: transcript)
        #expect(kept.keys.sorted() == ["S3"])
        #expect(!SpeakerNameGuesser.addressedNames(in: "Okay, let's go. Genau, Tom.").contains("Okay"))
    }
}

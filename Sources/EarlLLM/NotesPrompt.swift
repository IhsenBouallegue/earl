import EarlCore
import Foundation

// MARK: - Prompt

/// Everything the notes model is told, in one place so it can be measured
/// (see `tools/lab.sh notes`).
package struct NotesPrompt {
    /// S-1: the line above earlier meetings' notes in the prompt.
    package static let seriesHeading = "Earlier in this series (for context only; the transcript is what happened today):"

    package var system: String = Self.standardSystem
    /// Say whose view the transcript is from, and that the person who agreed
    /// to a task owns it, not the one who asked. Small models get this backwards.
    package var perspective: Bool = true
    /// Put the language rule in the user message, right before the format:
    /// small models ignore it in the system prompt.
    package var languageRule: Bool = true
    /// ISO code of the notes language; nil means the transcript's language.
    package var language: String?
    /// Who "Me" is.
    package var userName: String?
    /// S-1: earlier meetings of the series (`SeriesContext.text`), put before the transcript.
    package var seriesContext: String?
    /// S-1: the shape of the notes.
    package var kind: MeetingKind = MeetingKind.general

    package static let standardSystem = """
        You are a meeting assistant. You write concise, accurate meeting notes in Markdown. \
        In transcripts, "Me" is the user and "Them" is everyone else on the call (possibly several people). \
        Labels like "Speaker 2" are distinct people whose names aren't known; refer to them by these labels. \
        The people invited to the meeting may not all have spoken, and not everyone who spoke was invited: \
        give a "Speaker N" a name only when the transcript's own lines show who it is, never by matching \
        them to an invitee by elimination or role. Otherwise keep the label, including for action item owners. \
        Never invent facts that are not in the transcript.
        """

    package var perspectiveLine: String {
        let me = userName.map { "\($0) ('Me')" } ?? "the user ('Me')"
        return """
            The transcript is from the point of view of \(me). When someone asks another person to do \
            something, the action item belongs to the person who agreed to do it, not the one who asked. \
            Only list action items someone clearly agreed to or was clearly assigned.
            """
    }

    package var languageLine: String {
        guard let language else { return "Write the notes in the same language as the transcript." }
        return "Write the notes in \(NotesLanguage.englishName(language))."
    }

    /// Notes on one part of a long meeting.
    package func part(_ index: Int, of count: Int, intro: String, chunk: String) -> String {
        var rules = ""
        if perspective { rules += perspectiveLine + "\n\n" }
        if languageRule { rules += languageLine + " " }
        // S-1: the earlier meetings, so the parts keep what was said about them.
        let earlier = seriesBlock.isEmpty ? ""
            : seriesBlock + "Also note anything said today about these earlier to-dos and questions.\n\n"
        return """
            \(intro)\(earlier)This is part \(index) of \(count) of a meeting transcript. \
            \(partAsk)

            \(chunk)

            \(rules)\(Self.partTimeRule) Output only the bullets.
            """
    }

    /// The final notes, from the transcript or the notes on its parts.
    package func final(intro: String, material: String) -> String {
        var out = intro + seriesBlock + material + "\n\n" // S-1: earlier meetings before today's
        if perspective { out += perspectiveLine + "\n\n" }
        if kind == .oneOnOne { out += oneOnOneLine + "\n\n" } // S-1
        if let kindLine { out += kindLine + "\n\n" } // K-1
        if languageRule { out += languageLine + " Keep the headings in English, exactly as shown.\n\n" }
        out += """
            Write the meeting notes in exactly this format:

            TITLE: <a short title for the meeting, at most 6 words>
            HEADLINE: <what happened, one sentence, at most 12 words>


            """
        out += summarySection + sinceSection // S-1
        out += sections // K-1
        out += topicsSection // N-1
        out += "\n\nLeave out any section that would be empty (except \(summaryHeading))."
        out += "\n\n" + Self.timeRule // N-1
        // Said again after the English template, which otherwise pulls models
        // with thinking off into English (Bonsai 27B: 0 of 3 German notes without it).
        if languageRule {
            let language = language.map(NotesLanguage.englishName) ?? "the language of the transcript"
            out += "\n\nWrite the title, the headline and every bullet point in \(language). Only the headings stay in English."
        }
        return out
    }

    package init(system: String = Self.standardSystem, perspective: Bool = true, languageRule: Bool = true, language: String? = nil, userName: String? = nil, seriesContext: String? = nil, kind: MeetingKind = MeetingKind.general) {
        self.system = system
        self.perspective = perspective
        self.languageRule = languageRule
        self.language = language
        self.userName = userName
        self.seriesContext = seriesContext
        self.kind = kind
    }
}

// MARK: - Remembering and shaping (S-1)

extension NotesPrompt {
    /// Small models copy context into the notes.
    package static let noCopyRule = "Never copy earlier items into today's notes unless they were discussed again today."

    /// Without it, gemma-4-e4b left the section out 2 of 3 times (`tools/lab.sh notes … --set series`).
    /// qwen3.8-27b on a real weekly marked a to-do done "implicitly, as nobody
    /// raised it as a blocker" and explained itself in brackets: done must be
    /// said, never inferred, and items nobody mentioned stay out.
    package static let sinceRule = """
        When today's transcript mentions an earlier to-do or question, say what happened to it under \
        "## Since last time": "- Done: <the to-do, in a few words>" only when someone says today that it is \
        finished, else "- <the to-do or question, in a few words>: <what moved>". Never conclude that something \
        is done because nobody mentioned it or it wasn't raised as a problem. Leave out earlier items nobody \
        talked about today. One short line per item, no explanations in brackets.
        """

    /// The earlier meetings and the rule that keeps them out of today's notes.
    package var seriesBlock: String {
        guard let seriesContext, !seriesContext.isEmpty else { return "" }
        return seriesContext + "\n\n" + Self.noCopyRule + " " + Self.sinceRule + "\n\n"
    }

    /// Stand-ups go round the table instead of summarising.
    package var summaryHeading: String { kind == .standup ? "Round the table" : "Summary" }

    package var summarySection: String {
        switch kind {
        case .standup: "## Round the table\n- Name: what they're on, any blocker (one bullet per person who spoke)\n\n"
        case .townHall: "## Summary\n<3-5 bullet points: the main messages>\n\n" // K-1
        case .talk: "## Summary\n<3-5 bullet points: what was presented and its main argument>\n\n" // K-1
        default: "## Summary\n<3-6 bullet points covering what the meeting was about>\n\n"
        }
    }

    /// Only with earlier meetings to compare against.
    package var sinceSection: String {
        guard !seriesBlock.isEmpty else { return "" }
        return """
            ## Since last time
            <bullet points: what moved on the earlier open to-dos and questions that came up today; \
            start a bullet with "Done:" only if today's transcript says that to-do is finished. Plain bullets, \
            no checkboxes. Leave out this section if nothing earlier came up.>


            """
    }

    package var oneOnOneLine: String {
        let me = userName.map { "\($0) ('Me')" } ?? "the user ('Me')"
        return "This is a one-to-one. Write the summary from the point of view of \(me): what they learned and what they owe."
    }
}

// MARK: - Times and topics (N-1)

extension NotesPrompt {
    /// Every line says when it was said, so Earl can check it against the
    /// transcript and link it to that moment. Earl checks; the model copies.
    package static let timeRule = """
        End every bullet and every to-do with the time of the transcript line it comes from, in square \
        brackets, copied exactly from that line: [12:41]. Never make up a time.
        """

    /// Parts of a long meeting keep their times for the final notes.
    package static let partTimeRule = "End each bullet with the time of the transcript line it comes from, copied exactly: [12:41]."

    /// A few topics by where they start: the page's chapters. Stand-ups go
    /// round the table instead.
    package var topicsSection: String {
        guard kind != .standup else { return "" }
        return """


            ## Topics
            - [the time the topic starts] <the topic in 2 to 4 words>
            (2 to 5 topics in the order they came up; leave out this section if the meeting had one subject)
            """
    }
}

// MARK: - The shape of the notes (K-1)

extension NotesPrompt {
    /// Who "Me" is in an owner: the name, so the to-do reads as yours.
    private var meOwner: String { userName ?? "Me" }

    /// What a part of a long meeting should collect.
    package var partAsk: String {
        let what = switch kind {
        case .townHall:
            "the main messages, announcements (news, changes, dates, numbers), anything the audience was asked to do, and questions asked with the answers given"
        case .talk:
            "the main points, ideas, facts and recommendations worth remembering, anything the audience was asked to do, and questions asked with the answers given"
        default:
            "topics discussed, key points, decisions, action items (with who owns them) and open questions"
        }
        return "Extract detailed bullet-point notes: \(what)."
    }

    /// Listening kinds: real Q&A only, and "For you" only for real asks. On a
    /// real all-hands qwen3.8-27b put security advice ("check the URL") and
    /// "no questions from the audience" in; on a demo, "ask the team if you
    /// have questions".
    package static let listeningRule = """
        "For you" is for concrete things to do, ideally with a date (vote by the 18th, fill in the survey): \
        general advice, good practice and invitations like "reach out if you have questions" are not to-dos; \
        put advice worth keeping with the other points, and leave out "For you" if nothing concrete was asked. \
        Under "Questions asked", only questions someone actually asked; leave the section out if there were none.
        """

    /// Said again in the template, where small models look.
    package static let forYouHint = "a concrete thing the audience was asked to do, with any date (never advice or \"reach out if you have questions\"; no such thing, no section)"
    package static let questionsHint = "- question → the answer given, on one line (only questions someone asked; none asked, no section)"

    /// What kind of meeting it was, and what that means for the notes.
    package var kindLine: String? {
        switch kind {
        case .townHall:
            return """
                This was a town hall: leaders or organisers informed a large audience. An audience decides nothing, \
                so there are no decisions. Announcements are news, changes, dates and numbers that were shared. \
                Under "For you", list only what the audience or \(meOwner) was asked to do; the speakers' own \
                to-dos are not the audience's. \(Self.listeningRule)
                """
        case .talk:
            return """
                This was a talk or demo: one or two people presented to listeners, \(meOwner) among them. Nothing \
                was decided by the listeners. Key points are what's worth remembering: ideas, facts, \
                recommendations, numbers. The presenters' own to-dos (their slides, their follow-ups) are not \
                \(meOwner)'s: under "For you", list only what the audience was asked to do or what \(meOwner) \
                offered to do. \(Self.listeningRule)
                """
        case .general, .standup:
            return """
                Decisions are only what the people in this meeting agreed or decided together today; what someone \
                presented, explained or announced is not a decision.
                """
        case .oneOnOne:
            return nil
        }
    }

    /// The sections after the summary (and "Since last time").
    package var sections: String {
        switch kind {
        case .townHall:
            return """
                ## Announcements
                <bullet points: what was announced, with dates and numbers>

                ## For you
                - [ ] \(meOwner): \(Self.forYouHint)

                ## Questions asked
                \(Self.questionsHint)
                """
        case .talk:
            return """
                ## Key points
                <bullet points: ideas, facts and recommendations worth remembering>

                ## Questions asked
                \(Self.questionsHint)

                ## For you
                - [ ] \(meOwner): \(Self.forYouHint)
                """
        default:
            return """
                ## Decisions
                <bullet points>

                ## Action items
                - [ ] Name: task (write the owner's name plainly, without brackets)

                ## Open questions
                <bullet points>
                """
        }
    }
}

// MARK: - Checking the answer

package enum NotesCheck {
    /// Usable notes: a "## Summary" heading with something under a heading.
    /// Empty answers, answers that are only a TITLE line (both seen from a
    /// model loaded with too small a context) and free text all fail.
    package static func isValid(_ output: String) -> Bool {
        let body = Summarizer.parse(output).markdown
        let lines = body.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        // S-1: a stand-up's summary is "Round the table".
        guard lines.contains(where: { $0.lowercased().hasPrefix("## summary") || $0.lowercased().hasPrefix("## round the table") })
        else { return false }
        return lines.contains { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    package static let emptyMessage = """
        The summary model returned nothing, twice. Check that the model is loaded in LM Studio \
        (a larger context helps), then retry.
        """
}

// MARK: - Notes language

package enum NotesLanguage {
    package static let automatic = "auto"
    /// "Same as the meeting", English, German.
    package static let options: [(code: String, name: String)] = [
        (automatic, "Same as the meeting"), ("en", "English"), ("de", "German"),
    ]

    /// The language to ask for: the setting, else the language Whisper heard.
    package static func resolve(setting: String, detected: String?) -> String? {
        if setting != automatic { return setting }
        guard let detected, detected != automatic, !detected.isEmpty else { return nil }
        return detected
    }

    package static func englishName(_ code: String) -> String {
        Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }
}

// MARK: - Summary context

/// What the summarizer is told about the meeting beyond the transcript.
package struct SummaryContext {
    package var title: String?
    package var participants: [String]
    package var userName: String?

    /// `nil` when there's nothing to add.
    package init?(_ info: MeetingInfo, userName: String?) {
        title = info.calendarTitle
        // Q-3: cleaned the same way the Whisper prompt is, so a mailing list
        // or an "-Extern" suffix doesn't reach the notes model as a name.
        participants = VocabularyPrompt.cleanedAttendeeNames(info.attendees ?? [])
        self.userName = userName ?? info.attendees?.first(where: \.isMe)?.name
        if title == nil && participants.isEmpty && self.userName == nil { return nil }
    }

    /// One line for the top of the user message.
    package var line: String {
        var parts: [String] = []
        if let title { parts.append("Meeting: \(title).") }
        if !participants.isEmpty { parts.append("Participants: \(participants.joined(separator: ", ")).") }
        if let userName { parts.append("'Me' in the transcript is \(userName).") }
        return parts.joined(separator: " ") + "\n\n"
    }
}

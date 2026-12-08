import Foundation

/// E-1: how Earl reads the sections of a meeting's notes, shared by the
/// front page (FrontPageNotes) and the bench.
package enum NotesSections {
    package enum Kind { case summary, decisions, actions, open, other, since, points, answered, topics, discussed } // S-1: since; K-1: points, answered; N-1: topics, discussed

    /// Headings are asked for in English, but older notes and some models
    /// write them in the meeting's language.
    package static func kind(of heading: String) -> Kind {
        let h = heading.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { h.contains($0) } }
        // S-1: first, so "Since last time: open items" isn't taken for open questions.
        if has(["since last time", "since the last", "seit dem letzten", "seit letztem"]) { return .since }
        if has(["round the table", "runde"]) { return .summary }
        // N-1: the meeting's topics by start time, and what was said on them.
        if h == "topics" || h == "themen" { return .topics }
        if h == "discussed" || h == "besprochen" { return .discussed }
        // K-1: before "question" (open) and "for you" (actions).
        if has(["questions asked", "q&a", "q & a", "asked and answered", "fragen und antworten", "gestellte fragen"]) {
            return .answered
        }
        if has(["announce", "key point", "worth remembering", "takeaway", "ankündigung", "mitteilung", "kernpunkt",
                "kernaussage", "wichtigste punkte"]) {
            return .points
        }
        if has(["for you", "für dich", "für sie"]) { return .actions }
        if has(["action", "to-do", "todo", "aufgabe", "next step", "nächste schritte"]) { return .actions }
        if has(["decision", "decided", "entscheid", "beschlo", "beschluss"]) { return .decisions }
        if has(["open", "offen", "question", "frage"]) { return .open }
        if has(["summary", "zusammenfassung", "overview", "überblick"]) { return .summary }
        return .other
    }

    /// The bullet's text; its time ("[01:21]", N-1) left off unless `keepsTime`.
    package static func bulletText(_ line: String, keepsTime: Bool = false) -> String {
        let text = bulletBody(line)
        return keepsTime ? text : NoteStamp.strip(text)
    }

    private static func bulletBody(_ line: String) -> String {
        var s = Substring(line)
        if let first = s.first, "-*•+".contains(first), s.dropFirst().first == " " {
            s = s.dropFirst(2)
        } else if let dot = s.firstIndex(of: "."), dot > s.startIndex, s[..<dot].allSatisfy(\.isNumber),
                  s[s.index(after: dot)...].first == " " {
            s = s[s.index(after: dot)...]
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// The notes say this one is done ("Done: sent the patch list", "Patch
    /// list sent (erledigt)"), and not "not done yet".
    package static func isDone(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter && $0 != "-" }.map(String.init)
        let doneWords: Set<String> = ["done", "erledigt", "completed", "abgeschlossen"]
        // "not done", "not yet done", "noch nicht erledigt"
        let negations: Set<String> = ["not", "nicht", "yet", "never", "nie"]
        return words.indices.contains { i in
            doneWords.contains(words[i]) && (i == 0 || !negations.contains(words[i - 1]))
        }
    }

    /// The plain bullets under the headings of `kind` (checkbox lines are to-dos, not counted).
    package static func bullets(_ markdown: String, of kind: Kind) -> [String] {
        var current = Kind.summary
        var out: [String] = []
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                current = Self.kind(of: line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                continue
            }
            guard current == kind, line.range(of: #"^([-*+]|\d+\.)\s*\[[ xX]\]"#, options: .regularExpression) == nil else { continue }
            let text = bulletText(line)
            if !text.isEmpty { out.append(text) }
        }
        return out
    }
}

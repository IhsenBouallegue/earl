import Foundation

// N-1: every line of the notes says when it was said ("… [01:21]"), and
// Earl checks that against the transcript once, right after the notes are
// written: a time the words support stays, a time that's off is moved to
// the turn that does support it, a time nothing supports is taken out. What
// summary.md keeps is then true without the transcript, so the page can
// place lines in their topics and on the meeting's strip even when the
// transcript or the audio is gone.

/// A note line's time: "text [01:21]", "[01:21] text", "(1:02:03)".
package enum NoteStamp {
    private static let time = #"\d{1,2}:\d{2}(?::\d{2})?"#
    /// One or more times in brackets, at the end of a line (a trailing period may follow).
    private static let trailing = try! NSRegularExpression(
        pattern: #"\s*[\[(](\#(time))(?:\s*[,–\-]\s*\#(time))*[\])]\s*\.?\s*$"#)
    /// A time in brackets at the start of a line, as transcripts are written.
    private static let leading = try! NSRegularExpression(pattern: #"^\s*\[(\#(time))\]\s*"#)

    /// The line without its time, and the time in seconds.
    package static func split(_ text: String) -> (text: String, seconds: Double?) {
        let ns = text as NSString
        if let m = trailing.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            let rest = ns.replacingCharacters(in: m.range, with: "")
            // "Ship it [01:21]." keeps its period.
            let ended = text.trimmingCharacters(in: .whitespaces).hasSuffix(".") && !rest.hasSuffix(".") ? rest + "." : rest
            return (ended.trimmingCharacters(in: .whitespaces), seconds(ns.substring(with: m.range(at: 1))))
        }
        if let m = leading.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            return (ns.replacingCharacters(in: m.range, with: "").trimmingCharacters(in: .whitespaces),
                    seconds(ns.substring(with: m.range(at: 1))))
        }
        return (text, nil)
    }

    /// The line without its time.
    package static func strip(_ text: String) -> String { split(text).text }

    /// "01:21" → 81, "1:02:03" → 3723.
    package static func seconds(_ s: String) -> Double? {
        let parts = s.split(separator: ":").compactMap { Int($0) }
        switch parts.count {
        case 2: return Double(parts[0] * 60 + parts[1])
        case 3: return Double(parts[0] * 3600 + parts[1] * 60 + parts[2])
        default: return nil
        }
    }

    /// 81 → "01:21", as the transcript writes it.
    package static func format(_ seconds: Double) -> String { Meeting.timestamp(seconds) }

    /// "text" + 81 → "text [01:21]".
    package static func join(_ text: String, _ seconds: Double?) -> String {
        guard let seconds else { return text }
        return text + " [" + format(seconds) + "]"
    }
}

/// A topic of the meeting: where it starts and what it's called.
package struct NoteTopic: Equatable, Sendable {
    package var start: Double
    package var title: String

    package init(start: Double, title: String) {
        self.start = start
        self.title = title
    }
}

package enum NotesGrounding {
    /// How far from its time a line may have been said (models round, and
    /// cite where a thread starts rather than where it was settled).
    static let window: Double = 150

    /// The turn a line was said in: near its time when the words agree,
    /// else the turn anywhere that shares most of its words. nil when
    /// nothing supports it: no moment is better than a wrong one.
    package static func anchor(_ text: String, near seconds: Double?, in turns: [Turn]) -> Int? {
        let words = significantWords(text)
        if let seconds {
            var best: (index: Int, common: Int, distance: Double)?
            for (i, turn) in turns.enumerated() where turn.end >= seconds - window && turn.start <= seconds + window {
                let common = words.intersection(significantWords(turn.text)).count
                let distance = turn.start <= seconds && seconds <= turn.end ? 0 : min(abs(turn.start - seconds), abs(turn.end - seconds))
                if common > (best?.common ?? 0) || (common == best?.common && distance < best!.distance) {
                    best = (i, common, distance)
                }
            }
            // Near its time, a quarter of its words will do: the line sums
            // up, the turn says it at length.
            if let best, best.common >= max(1, Int((Double(words.count) * 0.25).rounded(.up))), best.common >= min(2, words.count) {
                return best.index
            }
            // A line that sums up several turns: what was said around its
            // time, taken together, carries a good part of its words. The
            // receipt is then the turn there that carries most of them.
            let around = turns.filter { $0.end >= seconds - window && $0.start <= seconds + window }
                .reduce(into: Set<String>()) { $0.formUnion(significantWords($1.text)) }
            let together = words.intersection(around).count
            if let best, best.common >= 2, words.count >= 6,
               Double(together) / Double(words.count) >= 0.4 {
                return best.index
            }
        }
        return anywhere(words, in: turns)
    }

    /// The turn sharing the most of a line's longer words, when it shares at
    /// least half of them (and two).
    static func anywhere(_ words: Set<String>, in turns: [Turn]) -> Int? {
        guard words.count >= 2 else { return nil }
        var best: (index: Int, common: Int)?
        for (i, turn) in turns.enumerated() {
            let common = words.intersection(significantWords(turn.text)).count
            if common > (best?.common ?? 0) { best = (i, common) }
        }
        guard let best, best.common >= 2, Double(best.common) / Double(words.count) >= 0.5 else { return nil }
        return best.index
    }

    /// The turn at a moment: the one being said then, else the nearest start.
    package static func turn(at seconds: Double, in turns: [Turn]) -> Int? {
        if let i = turns.firstIndex(where: { $0.start <= seconds && seconds <= $0.end }) { return i }
        return turns.indices.min { abs(turns[$0].start - seconds) < abs(turns[$1].start - seconds) }
    }

    /// summary.md with every line's time checked against the transcript:
    /// kept, moved to the turn that supports it, or taken out. Lines without
    /// a time get one when a turn clearly says them. Topic starts snap to the
    /// turn they begin with. `trustTimes`: the notes aren't in the
    /// transcript's language, so words can't be compared; times that fall on
    /// a turn stay.
    package static func ground(_ markdown: String, turns: [Turn], trustTimes: Bool = false) -> String {
        guard !turns.isEmpty else { return markdown }
        let sorted = turns.sorted { $0.start < $1.start }
        var inTopics = false
        var lines = markdown.components(separatedBy: "\n")
        for i in lines.indices {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                inTopics = NotesSections.kind(of: trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) == .topics
                continue
            }
            guard let bullet = bulletRange(line) else { continue }
            let body = String(line[bullet])
            let (text, seconds) = NoteStamp.split(body)
            if inTopics {
                // A topic is a heading for what follows, not a claim: keep its
                // time, on the turn that starts there.
                guard let seconds, let t = turn(at: seconds, in: sorted) else { continue }
                lines[i] = String(line[..<bullet.lowerBound]) + NoteStamp.join(text, sorted[t].start)
                continue
            }
            var at: Double?
            if trustTimes, let seconds, let t = turn(at: seconds, in: sorted), abs(sorted[t].start - seconds) <= 30 {
                at = sorted[t].start
            } else if let t = anchor(text, near: seconds, in: sorted) {
                at = sorted[t].start
            }
            if at != seconds || NoteStamp.split(body).text != body {
                lines[i] = String(line[..<bullet.lowerBound]) + NoteStamp.join(text, at)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The topics in summary.md, in order, from "## Topics" lines like "- [18:10] Hall B or Hall C first".
    package static func topics(_ markdown: String) -> [NoteTopic] {
        var out: [NoteTopic] = []
        var inTopics = false
        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                inTopics = NotesSections.kind(of: line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) == .topics
                continue
            }
            guard inTopics, !line.isEmpty else { continue }
            let (title, seconds) = NoteStamp.split(NotesSections.bulletText(line, keepsTime: true))
            guard let seconds, !title.isEmpty else { continue }
            out.append(NoteTopic(start: seconds, title: title))
        }
        // In order, one per moment.
        var seen = Set<Double>()
        return out.sorted { $0.start < $1.start }.filter { seen.insert($0.start).inserted }
    }

    /// The part of a line after its bullet and checkbox ("- [ ] ", "1. ").
    static func bulletRange(_ line: String) -> Range<String.Index>? {
        let parts = NotesSectionsLine.lead(line)
        guard !parts.isEmpty else { return nil }
        return line.index(line.startIndex, offsetBy: parts.count)..<line.endIndex
    }

    package static func significantWords(_ text: String) -> Set<String> {
        let folded = text.replacingOccurrences(of: "ß", with: "ss")
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        // Stems, so "Datenbankthemen" meets "Datenbank" and "eingearbeitet" meets "eingearbeiteten".
        return Set(words.filter { ($0.count >= 4 || $0.allSatisfy(\.isNumber)) && !stopWords.contains($0) }
            .map { $0.count > 6 ? String($0.prefix(6)) : $0 })
    }

    package static let stopWords: Set<String> = [
        "with", "that", "this", "from", "have", "will", "into", "about", "them", "they", "their", "there", "what",
        "when", "then", "than", "also", "just", "some", "before", "after", "does", "make", "sure", "were", "been",
        "would", "could", "should", "which", "while", "only", "need", "needs", "said",
        "eine", "einen", "einem", "einer", "nicht", "noch", "oder", "aber", "dass", "wird", "werden", "sind", "bitte",
        "auch", "dann", "denn", "dies", "diese", "dieser", "diesem", "wenn", "wurde", "haben", "hatte", "soll", "sollen",
        "muss", "kann", "schon", "sich", "mehr", "weil", "beim", "einmal", "dafur", "damit",
    ]
}

/// The bullet and checkbox at the start of a notes line.
enum NotesSectionsLine {
    /// "- [ ] " in "- [ ] Omar: firmware", "" when the line isn't a bullet.
    static func lead(_ line: String) -> String {
        let chars = Array(line)
        var i = 0
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
        if i < chars.count, "-*+•".contains(chars[i]), i + 1 < chars.count, chars[i + 1] == " " {
            i += 2
        } else {
            var j = i
            while j < chars.count, chars[j].isNumber { j += 1 }
            guard j > i, j + 1 < chars.count, chars[j] == ".", chars[j + 1] == " " else { return "" }
            i = j + 2
        }
        while i < chars.count, chars[i] == " " { i += 1 }
        if i + 2 < chars.count, chars[i] == "[", " xX".contains(chars[i + 1]), chars[i + 2] == "]" {
            i += 3
            while i < chars.count, chars[i] == " " { i += 1 }
        }
        return String(chars[..<i])
    }
}

/// N-1: what Earl's check did to the times, for logs and the bench.
package enum NotesGroundingReport {
    package static func line(before: String, after: String) -> String {
        let b = before.components(separatedBy: "\n"), a = after.components(separatedBy: "\n")
        var lines = 0, given = 0, kept = 0, moved = 0, removed = 0, added = 0
        for i in b.indices where i < a.count && !NotesSectionsLine.lead(b[i]).isEmpty {
            let was = NoteStamp.split(NotesSections.bulletText(b[i], keepsTime: true)).seconds
            let now = NoteStamp.split(NotesSections.bulletText(a[i], keepsTime: true)).seconds
            lines += 1
            if was != nil { given += 1 }
            switch (was, now) {
            case let (w?, n?): if abs(w - n) <= 60 { kept += 1 } else { moved += 1 }
            case (_?, nil): removed += 1
            case (nil, _?): added += 1
            default: break
            }
        }
        return "\(lines) lines, \(given) with a time: \(kept) kept (within a minute), \(moved) moved, \(removed) unsupported; \(added) found"
    }
}

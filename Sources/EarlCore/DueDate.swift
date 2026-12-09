import Foundation

/// T-2: the day a to-do's own words set, counted from when it was said.
/// Deterministic and conservative: only clear deadline phrases count ("by
/// Friday", "tomorrow", "this week", "by the 24th", "bis Montag", "24.12."),
/// so a to-do without one simply has no date. Nothing is guessed.
package enum DueDate {
    /// The start of the day the words name, or nil.
    package static func parse(_ text: String, said: Date, calendar: Calendar = .current) -> Date? {
        let s = " " + text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: ";", with: " ") + " "
        let day = calendar.startOfDay(for: said)
        func plus(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: day) ?? day }

        // Today and tomorrow.
        if has(s, ["today", "end of day", "end of the day", " eod ", "heute", "tonight"]) { return day }
        if has(s, ["tomorrow", " morgen "]) && !has(s, ["guten morgen", "morgens"]) { return plus(1) }

        // Weeks and months.
        if has(s, ["next week", "nächste woche", "naechste woche", "kommende woche"]) {
            return friday(of: plus(7), calendar: calendar)
        }
        if has(s, ["this week", "end of the week", "end of week", "end of this week", "diese woche",
                   "ende der woche", "bis freitag dieser woche", "by the weekend", "vor dem wochenende"]) {
            return friday(of: day, calendar: calendar)
        }
        if has(s, ["end of the month", "end of month", "monatsende", "ende des monats", "ende monat"]) {
            return calendar.dateInterval(of: .month, for: day).flatMap {
                calendar.date(byAdding: .day, value: -1, to: $0.end)
            }.map { calendar.startOfDay(for: $0) }
        }

        // A weekday after a deadline word: "by Friday", "until Monday", "bis Montag".
        for (names, weekday) in weekdays {
            // The name alone first: most to-dos name no weekday, and the lead
            // phrases can only be there when the name is.
            let named = names.contains { name in
                s.contains(name) && leads.contains { s.contains(" \($0) \(name)") || s.contains(" \($0) next \(name)") }
            }
            if named { return next(weekday: weekday, after: day, calendar: calendar) }
        }

        // A date: "24 Dec", "Dec 24", "24. Dezember", "the 24th", "24.12.".
        if let date = calendarDate(in: s, said: day, calendar: calendar) { return date }
        return nil
    }

    // MARK: Words

    static let leads = ["by", "until", "till", "before", "on", "due", "this", "next", "bis", "am", "zum",
                        "vor", "spätestens", "bis zum", "bis spätestens"]

    /// Calendar weekday numbers (Sunday = 1).
    static let weekdays: [([String], Int)] = [
        (["monday", "montag", "mon "], 2), (["tuesday", "dienstag", "tue "], 3),
        (["wednesday", "mittwoch", "wed "], 4), (["thursday", "donnerstag", "thu "], 5),
        (["friday", "freitag", "fri "], 6), (["saturday", "samstag"], 7), (["sunday", "sonntag"], 1),
    ]

    static let months: [(String, Int)] = [
        ("january", 1), ("januar", 1), ("jan", 1), ("february", 2), ("februar", 2), ("feb", 2),
        ("march", 3), ("märz", 3), ("maerz", 3), ("mar", 3), ("april", 4), ("apr", 4), ("may", 5), ("mai", 5),
        ("june", 6), ("juni", 6), ("jun", 6), ("july", 7), ("juli", 7), ("jul", 7), ("august", 8), ("aug", 8),
        ("september", 9), ("sept", 9), ("sep", 9), ("october", 10), ("oktober", 10), ("oct", 10), ("okt", 10),
        ("november", 11), ("nov", 11), ("december", 12), ("dezember", 12), ("dec", 12), ("dez", 12),
    ]

    private static func has(_ s: String, _ phrases: [String]) -> Bool {
        phrases.contains { s.contains($0) }
    }

    // MARK: Days

    /// The first such weekday after `day` (a week on, when said on that weekday).
    static func next(weekday: Int, after day: Date, calendar: Calendar) -> Date {
        let today = calendar.component(.weekday, from: day)
        var ahead = (weekday - today + 7) % 7
        if ahead == 0 { ahead = 7 }
        return calendar.date(byAdding: .day, value: ahead, to: day) ?? day
    }

    /// The Friday of the week `day` falls in (Monday-first weeks).
    static func friday(of day: Date, calendar: Calendar) -> Date {
        let today = calendar.component(.weekday, from: day) // Sunday = 1
        let fromMonday = (today + 5) % 7
        return calendar.date(byAdding: .day, value: 4 - fromMonday, to: day) ?? day
    }

    private static func calendarDate(in s: String, said day: Date, calendar: Calendar) -> Date? {
        let saidMonth = calendar.component(.month, from: day)
        let saidYear = calendar.component(.year, from: day)

        func make(_ d: Int, _ m: Int) -> Date? {
            guard (1...31).contains(d), (1...12).contains(m) else { return nil }
            // Earlier in the year than when it was said, by more than two months: next year's.
            var year = saidYear
            if m < saidMonth - 2 || (saidMonth >= 11 && m <= 2) { year += 1 }
            guard let date = calendar.date(from: DateComponents(year: year, month: m, day: d)),
                  calendar.component(.day, from: date) == d else { return nil }
            return calendar.startOfDay(for: date)
        }

        // "24 Dec", "24. Dezember", "24th of December"
        if let m = firstMatch(dayMonth, in: s),
           let d = Int(m[1]), let month = months.first(where: { $0.0 == m[2] })?.1 { return make(d, month) }
        // "Dec 24", "December 24th"
        if let m = firstMatch(monthDay, in: s),
           let d = Int(m[2]), let month = months.first(where: { $0.0 == m[1] })?.1 { return make(d, month) }
        // "24.12." or "24.12.2026"
        if let m = firstMatch(numeric, in: s),
           let d = Int(m[1]), let month = Int(m[2]) { return make(d, month) }
        // "by the 24th", "on the 3rd": this month's, or next month's if it has passed.
        if let m = firstMatch(ordinal, in: s),
           let d = Int(m[1]) {
            let dayOfMonth = calendar.component(.day, from: day)
            let month = d >= dayOfMonth ? saidMonth : saidMonth % 12 + 1
            return make(d, month)
        }
        return nil
    }

    // Compiled once: building them for every to-do made the To-dos page slow to open.
    private static let monthAlternatives = months.map(\.0).sorted { $0.count > $1.count }.joined(separator: "|")
    private static let dayMonth = regex(#"(?<![\d.])(\d{1,2})(?:st|nd|rd|th|\.)?\s+(?:of\s+)?("# + monthAlternatives + #")\b"#)
    private static let monthDay = regex(#"\b("# + monthAlternatives + #")\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b"#)
    private static let numeric = regex(#"(?<![\d.])(\d{1,2})\.(\d{1,2})\.(?:\d{2,4})?(?!\d)"#)
    private static let ordinal = regex(#"\b(?:by|until|before|on|due)\s+(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)\b"#)

    private static func regex(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern) }

    private static func firstMatch(_ re: NSRegularExpression?, in s: String) -> [String]? {
        guard let re, let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }
}

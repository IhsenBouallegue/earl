import EarlCore
import EarlLLM
import SwiftUI

// T-2: the To-dos page by when. Yours in three columns (This week, Later, No
// date) read from each to-do's own words; what others owe you by person at the
// right edge. To-dos come from notes and can be wrong, so lateness is a quiet
// note on the line, never a count that shouts. Everything sits in fixed slots:
// the "done" switch lives in the subline, ticked lines stay where they were
// until you leave the page, and empty columns keep their place.

// MARK: - Model

/// One task, said in one meeting or (merged) in several.
struct TodoEntry: Identifiable, Equatable {
    /// Newest first.
    var items: [ActionItem]
    var due: Date?
    var said: Date
    var id: String { items[0].id }
    var item: ActionItem { items[0] }
    var done: Bool { items.allSatisfy(\.done) }
}

/// Others' entries for one person (owner nil: no one named).
struct TodoPerson: Identifiable, Equatable {
    var owner: String?
    var look: AvatarLook
    var entries: [TodoEntry]
    var id: String { owner.map(ActionItems.normalize) ?? "" }
}

struct TodoBoard: Equatable {
    var week: [TodoEntry] = []
    var later: [TodoEntry] = []
    var undated: [TodoEntry] = []
    /// Undated and more than a month old, or late by more than a month: folded.
    var older: [TodoEntry] = []
    var owed: [TodoPerson] = []
    var openMine = 0
    var openOwed = 0
    var doneCount = 0
    /// Others' open to-dos older than a month, left off the rail.
    var owedOlder = 0

    static let staleAfter: TimeInterval = 30 * 86_400

    /// What a board is built from, to tell when it needs building again.
    struct Inputs: Equatable {
        var items: [ActionItem]
        var meetingsVersion: Int
        var userName: String?
        var day: Date
        var showDone: Bool
        var keep: Set<String>
    }

    /// `keep`: ids of entries ticked while the page is open; they stay in place.
    static func make(items: [ActionItem], meetings: [Meeting], userName: String?, now: Date,
                     showDone: Bool = false, keep: Set<String> = [], calendar: Calendar = .current) -> TodoBoard {
        let byID = Dictionary(meetings.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let said: (ActionItem) -> Date = { byID[$0.meetingID]?.info.startedAt ?? now }
        let sorted = items.filter { byID[$0.meetingID] != nil }.sorted { said($0) > said($1) }
        let isMine: (ActionItem) -> Bool = { ActionItems.isMine(owner: $0.owner, userName: userName) }

        func entries(_ items: [ActionItem]) -> [TodoEntry] {
            var out: [TodoEntry] = []
            // Each entry's first line, owner and text made ready once: comparing
            // every to-do with every other is what made the page slow to open.
            var firsts: [(owner: String, text: ActionItems.Compared)] = []
            for item in items {
                let owner = ActionItems.normalize(item.owner ?? ""), text = ActionItems.Compared(item.text)
                // The same task said again (in a later stand-up, say) is one line.
                if let i = out.indices.first(where: { i in
                    out[i].done == item.done && firsts[i].owner == owner
                        && ActionItems.similarity(firsts[i].text, text) >= ActionItems.sameTaskThreshold
                }) {
                    out[i].items.append(item)
                    if out[i].due == nil { out[i].due = DueDate.parse(item.text, said: said(item), calendar: calendar) }
                    continue
                }
                out.append(TodoEntry(items: [item], due: DueDate.parse(item.text, said: said(item), calendar: calendar),
                                     said: said(item)))
                firsts.append((owner, text))
            }
            return out
        }

        let visible: (TodoEntry) -> Bool = { !$0.done || showDone || keep.contains($0.id) }
        let mine = entries(sorted.filter(isMine)).filter(visible)
        let others = entries(sorted.filter { !isMine($0) }).filter { !$0.done || keep.contains($0.id) }

        var board = TodoBoard()
        board.openMine = mine.filter { !$0.done }.count
        board.openOwed = others.filter { !$0.done }.count
        board.doneCount = entries(sorted.filter { isMine($0) && $0.done }).count

        let today = calendar.startOfDay(for: now)
        let weekEnd = calendar.dateInterval(of: .weekOfYear, for: now)?.end ?? today.addingTimeInterval(7 * 86_400)
        for e in mine {
            if let due = e.due {
                if due < today.addingTimeInterval(-staleAfter) { board.older.append(e) }
                else if due < weekEnd { board.week.append(e) }
                else { board.later.append(e) }
            } else if now.timeIntervalSince(e.said) > staleAfter {
                board.older.append(e)
            } else {
                board.undated.append(e)
            }
        }
        let byDue: (TodoEntry, TodoEntry) -> Bool = { ($0.due ?? .distantFuture, $1.said) < ($1.due ?? .distantFuture, $0.said) }
        // Open first, done (shown or just ticked) after, each in its order.
        func order(_ list: [TodoEntry], by less: (TodoEntry, TodoEntry) -> Bool) -> [TodoEntry] {
            list.filter { !$0.done || keep.contains($0.id) }.sorted(by: less)
                + list.filter { $0.done && !keep.contains($0.id) }.sorted(by: less)
        }
        board.week = order(board.week, by: byDue)
        board.later = order(board.later, by: byDue)
        board.undated = order(board.undated) { $0.said > $1.said }
        board.older = order(board.older) { $0.said > $1.said }

        var people: [TodoPerson] = []
        for e in others {
            // Older than a month: folded under the column, like your own.
            if !e.done, now.timeIntervalSince(e.said) > staleAfter, (e.due ?? .distantPast) < today {
                board.owedOlder += 1
                continue
            }
            var key = ActionItems.normalize(e.item.owner ?? "")
            // "Mm", "Okay": a filler word guessed as a name is no one.
            if SpeakerNameGuesser.fillers.contains(key) || key.hasPrefix("speaker ") { key = "" }
            if let i = people.firstIndex(where: { $0.id == key }) {
                people[i].entries.append(e)
            } else {
                let look = e.item.owner.flatMap { o in byID[e.item.meetingID].flatMap { TodoOwner.look(for: o, in: $0.speakers) } }
                people.append(TodoPerson(owner: key.isEmpty ? nil : e.item.owner, look: key.isEmpty ? .voice(3) : look ?? .voice(3),
                                         entries: [e]))
            }
        }
        // No one named last; the rest as they were said, newest first.
        board.owed = people.filter { $0.owner != nil } + people.filter { $0.owner == nil }
        board.openOwed = people.reduce(0) { $0 + $1.entries.filter { !$0.done }.count }
        return board
    }
}

enum TodoDue {
    /// "today", "tomorrow", "Thu", "18 Dec"; late: "was due Mon".
    static func label(_ due: Date, now: Date, calendar: Calendar = .current) -> (text: String, late: Bool) {
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day ?? 0
        let name: String
        switch days {
        case 0: name = "today"
        case 1: name = "tomorrow"
        case -1: name = "yesterday"
        case -6 ... -2, 2...6: name = due.formatted(.dateTime.weekday(.abbreviated))
        default: name = due.formatted(.dateTime.day().month(.abbreviated))
        }
        return days < 0 ? ("was due \(name)", true) : (name, false)
    }
}

// MARK: - Page

/// The page's look, without app state (rendered in tests).
struct TodoList: View {
    let items: [ActionItem]
    let meetings: [Meeting]
    /// `AppState.meetingsVersion`; with it the board is kept between draws.
    var meetingsVersion: Int?
    var userName: String?
    var sent: Set<String> = []
    var showDone = false
    var now = Date()
    var onToggle: (ActionItem) -> Void = { _ in }
    var onOpen: (String) -> Void = { _ in }
    var onSend: (ActionItem) -> Void = { _ in }
    var onSendMine: () -> Void = {}
    var onSetName: () -> Void = {}

    @State private var doneOpen: Bool?
    @State private var olderOpen = false
    /// Ticked while the page is open: they stay where they were.
    @State private var kept: Set<String> = []
    @State private var expanded: Set<String> = []

    /// Lines per person on the rail before "N more".
    static let perPerson = 3

    static let gap: CGFloat = 28
    static let columnMin: CGFloat = 230

    private var board: TodoBoard {
        let showDone = doneOpen ?? showDone
        guard let meetingsVersion else {
            return TodoBoard.make(items: items, meetings: meetings, userName: userName, now: now, showDone: showDone, keep: kept)
        }
        let key = TodoBoard.Inputs(items: items, meetingsVersion: meetingsVersion, userName: userName,
                                   day: Calendar.current.startOfDay(for: now), showDone: showDone, keep: kept)
        if let last = Self.last, last.key == key { return last.board }
        let board = TodoBoard.make(items: items, meetings: meetings, userName: userName, now: now, showDone: showDone, keep: kept)
        Self.last = (key, board)
        return board
    }

    /// The last board built. Sorting and merging every to-do takes a while, and
    /// the page is drawn several times on the way in and out; building it once
    /// per change keeps switching to To-dos instant.
    @MainActor private static var last: (key: TodoBoard.Inputs, board: TodoBoard)?

    var body: some View {
        let board = board
        VStack(spacing: 0) {
            Masthead(text: "To-dos") {
                let mineOpen = items.filter { !$0.done && ActionItems.isMine(owner: $0.owner, userName: userName) }
                if !mineOpen.isEmpty {
                    let allSent = mineOpen.allSatisfy { sent.contains($0.key) }
                    Button(allSent ? "Yours are in Reminders" : "Send yours to Reminders", action: onSendMine)
                        .buttonStyle(.plain)
                        .font(.paperLabel)
                        .foregroundStyle(Paper.inkMuted)
                        .disabled(allSent)
                        .help("Adds each of your open to-dos to the \"Earl\" list in Reminders, once")
                }
            }
            GeometryReader { geo in
                let width = geo.size.width - 2 * Paper.Space.pageX
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Your to-dos")
                            .font(.paperHeadline)
                            .foregroundStyle(Paper.ink)
                        subline(board).padding(.top, PageGrid.subline)
                        if userName == nil { nameHint.padding(.top, 22) }
                        if items.isEmpty {
                            empty.padding(.top, 30)
                        } else {
                            columns(board, width: width).padding(.top, 28)
                        }
                    }
                    .padding(.horizontal, Paper.Space.pageX)
                    .padding(.top, PageGrid.top)
                    .padding(.bottom, PageGrid.bottom)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .paperBackground()
        .onDisappear { kept = [] }
    }

    // MARK: Parts

    /// "9 open · 6 owed to you · 4 done": the done switch has a fixed home here.
    private func subline(_ board: TodoBoard) -> some View {
        HStack(spacing: 6) {
            Text("\(board.openMine) open")
            if board.openOwed > 0 { Text("· \(board.openOwed) owed to you") }
            if board.doneCount > 0 {
                Text("·")
                let open = doneOpen ?? showDone
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { doneOpen = !open }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: open ? "eye.slash" : "eye").font(.system(size: 12, weight: .semibold))
                        Text("\(board.doneCount) done")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(open ? "Hide done to-dos" : "Show done to-dos in their places")
            }
        }
        .font(PageGrid.sublineFont.monospacedDigit())
        .foregroundStyle(Paper.inkMuted)
    }

    /// T-2 (after real data): yours as one list down the page, This week,
    /// Later, No date one under the other (an empty one is left out), so a
    /// list that's mostly undated still reads well; owed to you beside it.
    @ViewBuilder
    private func columns(_ board: TodoBoard, width: CGFloat) -> some View {
        let rail = width >= 760 ? min(420, max(300, width * 0.36)) : 0
        HStack(alignment: .top, spacing: Self.gap * 1.6) {
            mineList(board).frame(maxWidth: 760, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            if rail > 0 { owedColumn(board).frame(width: rail) }
        }
        if rail == 0 { owedColumn(board).padding(.top, 30) }
    }

    private func mineList(_ board: TodoBoard) -> some View {
        let sections = [("This week", board.week), ("Later", board.later), ("No date", board.undated)]
            .filter { !$0.1.isEmpty }
        return VStack(alignment: .leading, spacing: 30) {
            if sections.isEmpty && board.older.isEmpty {
                column("Yours", [])
            }
            ForEach(Array(sections.enumerated()), id: \.element.0) { i, section in
                column(section.0, section.1, older: i == sections.count - 1 ? board.older : [])
            }
            if sections.isEmpty && !board.older.isEmpty { column("Yours", [], older: board.older) }
        }
    }

    private func header(_ title: String, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.paperTitle).foregroundStyle(Paper.ink)
                Spacer(minLength: 8)
                if count > 0 {
                    Text("\(count)").font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Paper.inkMuted)
                }
            }
            Rectangle().fill(Paper.ink).frame(height: 2)
        }
    }

    private func column(_ title: String, _ entries: [TodoEntry], older: [TodoEntry] = []) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(title, count: entries.filter { !$0.done }.count)
            if entries.isEmpty && older.isEmpty {
                Text("Nothing")
                    .font(.paperBody)
                    .foregroundStyle(Paper.inkMuted)
                    .padding(.vertical, 11)
            }
            ForEach(entries) { entry in row(entry) }
            if !older.isEmpty {
                MoreLine(text: "\(older.count) older than a month", open: olderOpen) {
                    withAnimation(.easeOut(duration: 0.2)) { olderOpen.toggle() }
                }
                .padding(.top, 10)
                if olderOpen { ForEach(older) { entry in row(entry) } }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func row(_ entry: TodoEntry) -> some View {
        TodoRow(entry: entry, meetings: entry.items.compactMap { i in meetings.first { $0.id == i.meetingID } },
                now: now, mine: true, sent: sent.contains(entry.item.key),
                onToggle: { toggle(entry) }, onOpen: onOpen, onSend: { onSend(entry.item) })
    }

    private func toggle(_ entry: TodoEntry) {
        kept.insert(entry.id)
        let done = !entry.done
        for item in entry.items where item.done != done { onToggle(item) }
    }

    private func owedColumn(_ board: TodoBoard) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Owed to you", count: board.openOwed)
            if board.owed.isEmpty && board.owedOlder == 0 {
                Text("Nobody owes you anything.")
                    .font(.paperBody)
                    .foregroundStyle(Paper.inkMuted)
                    .padding(.vertical, 11)
            }
            ForEach(Array(board.owed.enumerated()), id: \.element.id) { i, person in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 9) {
                        SpeakerAvatar.badge(person.look, size: 22)
                        Text(person.owner.map(AttendeeName.firstName) ?? "No one named")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(person.owner == nil ? Paper.inkMuted : Paper.ink)
                    }
                    let open = expanded.contains(person.id)
                    ForEach(open ? person.entries : Array(person.entries.prefix(Self.perPerson))) { entry in
                        TodoRow(entry: entry,
                                meetings: entry.items.compactMap { i in meetings.first { $0.id == i.meetingID } },
                                now: now, mine: false, sent: false,
                                onToggle: { toggle(entry) }, onOpen: onOpen, onSend: {})
                            .padding(.leading, 31)
                    }
                    if person.entries.count > Self.perPerson {
                        MoreLine(text: open ? "Fewer" : "\(person.entries.count - Self.perPerson) more", open: open) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if open { expanded.remove(person.id) } else { expanded.insert(person.id) }
                            }
                        }
                        .padding(.leading, 31)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 4)
                .overlay(alignment: .top) {
                    if i > 0 { Rectangle().fill(Paper.hairline).frame(height: 1) }
                }
            }
            if board.owedOlder > 0 {
                Text("\(board.owedOlder) older than a month, left out")
                    .font(.system(size: 13))
                    .foregroundStyle(Paper.inkMuted)
                    .padding(.top, 12)
            }
        }
    }

    private var nameHint: some View {
        HStack(spacing: 12) {
            Text("To-dos for “Me” count as yours. Add your name so Earl knows the rest.")
                .font(.paperBody)
                .foregroundStyle(Paper.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("Set your name", action: onSetName).buttonStyle(.paperSecondary)
        }
        .paperCard(padding: 12)
        .frame(maxWidth: 680, alignment: .leading)
    }

    private var empty: some View {
        HStack(alignment: .top, spacing: 12) {
            EarlAvatar(size: 32)
            EarlLine(lead: EarlVoice.nothingYet,
                     text: "When a meeting ends, the to-dos from its notes land here, yours first.")
        }
    }
}

/// One line: box, the task, then when and where from in small type. Late is
/// a word in the date, not an alarm. Reminders on hover, in a slot that's
/// always there so nothing moves.
private struct TodoRow: View {
    let entry: TodoEntry
    let meetings: [Meeting]
    let now: Date
    let mine: Bool
    let sent: Bool
    let onToggle: () -> Void
    let onOpen: (String) -> Void
    let onSend: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if mine {
                Button(action: onToggle) { TicketBox(checked: entry.done) }
                    .buttonStyle(.plain)
                    .padding(.top, 1)
                    .help(entry.done ? "Mark as not done" : "Mark as done")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.item.text)
                    .font(.system(size: 15))
                    .foregroundStyle(entry.done ? Paper.inkMuted : Paper.ink)
                    .strikethrough(entry.done, color: Paper.inkMuted)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                meta
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, mine ? 10 : 4)
        .overlay(alignment: .bottom) {
            if mine { Rectangle().fill(Paper.hairline).frame(height: 1) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var meta: some View {
        HStack(spacing: 5) {
            if let due = entry.due {
                let label = TodoDue.label(due, now: now)
                Text(label.text)
                    .fontWeight(label.late && !entry.done ? .semibold : .regular)
                    .foregroundStyle(label.late && !entry.done ? Paper.live : Paper.inkMuted)
                Text("·")
            }
            if let first = meetings.first {
                Button { onOpen(first.id) } label: {
                    Text(shortTitle(first))
                        .lineLimit(1)
                        .underline(hovering, color: Paper.inkMuted.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Open “\(first.info.title)”, \(BriefFormat.shortDay(first.info.startedAt))")
            }
            if meetings.count > 1 {
                Text("· said \(meetings.count)×")
                    .help(meetings.map { "\($0.info.title), \(BriefFormat.shortDay($0.info.startedAt))" }
                        .joined(separator: "\n"))
            }
            Spacer(minLength: 6)
            if mine && !entry.done {
                Button(sent ? "In Reminders" : "Reminders", action: onSend)
                    .buttonStyle(.plain)
                    .disabled(sent)
                    .opacity(hovering ? 1 : 0)
                    .help(sent ? "Already in Reminders" : "Send to Reminders")
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(Paper.inkMuted)
    }

    /// "Warehouse app rollout: weekly working session" → "Warehouse app rollout".
    private func shortTitle(_ m: Meeting) -> String {
        let title = m.info.title
        if let colon = title.firstIndex(of: ":"), title.distance(from: title.startIndex, to: colon) >= 6 {
            return String(title[..<colon])
        }
        return title
    }
}

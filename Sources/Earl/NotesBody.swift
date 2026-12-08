import EarlCore
import SwiftUI

// N-1: the notes as the meeting went. Lines sit under the topic they were
// said in, marked by what they are (highlighted: decided; ?: still open),
// with the moment they came from one hover away. Who does what runs beside
// them, by person. Everything here works from what the meeting still has:
// with no transcript there are no quotes, with no audio nothing plays, and
// with neither the times stay as plain text.

// MARK: - Lines

/// One line of the notes, wherever it came from in summary.md.
struct NoteItem: Identifiable, Equatable {
    enum Kind: Equatable { case point, decided, open, answered }

    let text: String
    let kind: Kind
    /// When it was said, as checked when the notes were written.
    let seconds: Double?
    /// Its place in the notes, to keep the notes' order among lines said at the same time.
    let order: Int

    var id: String { "\(order)|\(text)" }
}

/// A topic and its lines, or the lines no topic could take.
struct NoteGroup: Identifiable, Equatable {
    var title: String
    var start: Double?
    var length: Double?
    var items: [NoteItem]

    var id: String { "\(start ?? -1)|\(title)" }
}

enum NoteLayout {
    /// The lines of the page in the notes' order: the summary past Earl's
    /// paragraph, decisions, open questions, the listening kinds' points and answers.
    static func items(_ notes: FrontPageNotes, skippingSummary: Int) -> [NoteItem] {
        var out: [NoteItem] = []
        func add(_ lines: [String], _ kind: NoteItem.Kind) {
            for text in lines { out.append(NoteItem(text: text, kind: kind, seconds: notes.times[text], order: out.count)) }
        }
        add(Array(notes.summary.dropFirst(skippingSummary)), .point)
        add(notes.points, .point)
        add(notes.decisions, .decided)
        add(notes.open, .open)
        add(notes.answered, .answered)
        return out
    }

    /// Lines under the topic they were said in, in the order they were said.
    /// Topics nobody's line falls in are left out; lines without a time go
    /// last under `rest`.
    static func byTopic(_ items: [NoteItem], topics: [NoteTopic], duration: Double, rest: String) -> [NoteGroup] {
        let topics = topics.sorted { $0.start < $1.start }
        var groups = topics.enumerated().map { i, t in
            let end = i + 1 < topics.count ? topics[i + 1].start : max(duration, t.start)
            return NoteGroup(title: t.title, start: t.start, length: end - t.start, items: [])
        }
        var loose: [NoteItem] = []
        for item in items {
            guard let s = item.seconds, !groups.isEmpty else { loose.append(item); continue }
            let i = topics.lastIndex { $0.start <= s } ?? 0
            groups[i].items.append(item)
        }
        for i in groups.indices {
            groups[i].items = withoutRepeats(groups[i].items)
                .sorted { ($0.seconds ?? 0, $0.order) < ($1.seconds ?? 0, $1.order) }
        }
        var out = groups.filter { !$0.items.isEmpty }
        if !loose.isEmpty { out.append(NoteGroup(title: rest, start: nil, length: nil, items: loose)) }
        return out
    }

    /// A summary line that says what a decision or question beside it says
    /// (most of its words in that line) goes: said once is enough.
    static func withoutRepeats(_ items: [NoteItem]) -> [NoteItem] {
        let firm = items.filter { $0.kind != .point }.map { NotesGrounding.significantWords($0.text) }
        return items.filter { item in
            guard item.kind == .point else { return true }
            let words = NotesGrounding.significantWords(item.text)
            guard words.count >= 3 else { return true }
            return !firm.contains { Double(words.intersection($0).count) / Double(words.count) >= 0.6 }
        }
    }

    /// Without topics: by what the lines are, in the page's usual words.
    static func byKind(_ items: [NoteItem], words: PageWords, kind: MeetingKind) -> [NoteGroup] {
        let titles: [(NoteItem.Kind, String)] = [(.point, kind.isListening ? words.points(kind) : words.discussed),
                                                 (.decided, words.decided), (.open, words.stillOpen),
                                                 (.answered, words.answered)]
        return titles.compactMap { k, title in
            let lines = items.filter { $0.kind == k }
            return lines.isEmpty ? nil : NoteGroup(title: title, start: nil, length: nil, items: lines)
        }
    }
}

// MARK: - The body

/// The notes, by topic (or by kind), beside who does what.
struct NotesBody: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let notes: FrontPageNotes
    /// Summary lines Earl's paragraph already says.
    let briefed: Int
    let query: String
    let wide: Bool
    var railWidth: CGFloat = 320
    var interactive = true
    var onPlay: ((Turn) -> Void)?
    /// Opens the conversation at a turn (when there's no audio to play it).
    var onShow: ((Turn) -> Void)?
    var onSeek: ((Double) -> Void)?

    var body: some View {
        let words = PageWords(language: meeting.info.language)
        let kind = meeting.info.notesKind.flatMap(MeetingKind.init(rawValue:)) ?? .general
        // What happened on the left; what's still open goes right, with who owes what.
        let items = NoteLayout.items(notes, skippingSummary: notes.topics.isEmpty ? notes.summary.count : briefed)
            .filter { $0.kind != .open }
        let open = NoteLayout.items(notes, skippingSummary: notes.summary.count).filter { $0.kind == .open }
        let groups = notes.topics.isEmpty ? NoteLayout.byKind(items, words: words, kind: kind)
            : NoteLayout.byTopic(items, topics: notes.topics, duration: meeting.info.duration, rest: words.also)
        let people = !notes.todos.isEmpty || !open.isEmpty
        let rail = VStack(alignment: .leading, spacing: 30) {
            if !notes.todos.isEmpty {
                PeopleColumn(meeting: meeting, notes: notes, query: query, interactive: interactive, onPlay: onPlay)
            }
            if !open.isEmpty {
                section(words.stillOpen, start: nil, length: nil) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(open) { item in
                            NoteLine(meeting: meeting, item: item, query: query, interactive: interactive,
                                     onPlay: onPlay, onShow: onShow)
                        }
                    }
                }
            }
        }
        let left = VStack(alignment: .leading, spacing: 26) {
            if !notes.rounds.isEmpty {
                section(words.roundTable, start: nil, length: nil) {
                    RoundTable(meeting: meeting, lines: notes.rounds, query: query, interactive: interactive)
                }
            }
            ForEach(groups) { group in
                section(group.title, start: group.start, length: group.length) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(group.items) { item in
                            NoteLine(meeting: meeting, item: item, query: query, interactive: interactive,
                                     onPlay: onPlay, onShow: onShow)
                        }
                    }
                }
            }
        }
        if wide && people {
            HStack(alignment: .top, spacing: 48) {
                left.frame(maxWidth: .infinity, alignment: .topLeading)
                rail.frame(width: railWidth, alignment: .topLeading)
            }
        } else {
            VStack(alignment: .leading, spacing: 30) {
                if people { rail }
                left
            }
        }
    }

    private func section(_ title: String, start: Double?, length: Double?,
                         @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(title).font(.paperTitle(size: 19)).foregroundStyle(Paper.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let start {
                    TopicTime(start: start, length: length, onSeek: onSeek)
                }
            }
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// "18:10 · 23 min" beside a topic; the time plays from there when there's audio.
private struct TopicTime: View {
    let start: Double
    let length: Double?
    var onSeek: ((Double) -> Void)?
    @State private var hovering = false

    var body: some View {
        let minutes = length.map { max(1, Int(($0 / 60).rounded())) }
        let text = Meeting.timestamp(start) + (minutes.map { " · \($0) min" } ?? "")
        Group {
            if let onSeek {
                Button { onSeek(start) } label: {
                    Text(text).underline(hovering, color: Paper.inkMuted)
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("Play from here")
            } else {
                Text(text)
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(hovering ? Paper.ink : Paper.inkMuted)
    }
}

// MARK: - A line

/// One note line: its mark, its text, and on hover the moment it came from
/// (the turn's words and face, ▶ and its time) when the meeting still has them.
struct NoteLine: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let item: NoteItem
    let query: String
    var interactive = true
    var onPlay: ((Turn) -> Void)?
    var onShow: ((Turn) -> Void)?

    @State private var hovering = false
    @State private var editing = false

    private var receipt: Turn? {
        if let s = item.seconds, let i = NotesGrounding.turn(at: s, in: meeting.turns) { return meeting.turns[i] }
        // Notes from before times: the turn that clearly says it, or nothing.
        return meeting.turns.isEmpty ? nil : PageMemo.source(for: item.text, in: meeting)
    }

    var body: some View {
        let receipt = hovering && !editing ? receipt : nil
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                mark.frame(width: 14, alignment: .center)
                EditableLine(text: item.text, enabled: interactive && !state.isBusy(meeting.id), marker: nil,
                             onSave: { state.editNoteLine(meetingID: meeting.id, original: item.text, to: $0) }) {
                    content
                }
            }
            if let receipt {
                Receipt(meeting: meeting, turn: receipt, onPlay: onPlay, onShow: onShow)
                    .padding(.leading, 24)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            } else if hovering, let s = item.seconds, receiptless {
                // No transcript left: when it was said is all there is.
                Text(Meeting.timestamp(s))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Paper.inkMuted)
                    .padding(.leading, 24)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 10)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Paper.card)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Paper.hairline))
                .shadow(color: .black.opacity(0.07), radius: 9, y: 4)
                .opacity(hovering && (receipt != nil || receiptless) ? 1 : 0)
        }
        .padding(.horizontal, -10)
        .contentShape(Rectangle())
        .onHover { on in withAnimation(.easeOut(duration: 0.16)) { hovering = on } }
    }

    private var receiptless: Bool { meeting.turns.isEmpty && item.seconds != nil }

    @ViewBuilder
    private var mark: some View {
        switch item.kind {
        case .open:
            Text("?").font(.system(size: 15, weight: .heavy)).foregroundStyle(Paper.inkMuted)
                .accessibilityLabel("Still open")
        case .decided:
            DecidedMark()
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                .accessibilityLabel("Decided")
        case .point, .answered:
            Circle().fill(Paper.ticketDash).frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
        }
    }

    private var content: some View {
        let text = PageText.attributed(item.text, query: query)
        return Group {
            Text(text)
        }
        // Decided reads a touch firmer; its ◆ says the rest, the text stays plain ink.
        .font(.system(size: 15.5, weight: item.kind == .decided ? .medium : .regular))
        .lineSpacing(3)
        .foregroundStyle(Paper.ink)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The moment a line came from: the speaker's face and their words, and
/// ▶ with its time when the audio is there.
struct Receipt: View {
    let meeting: Meeting
    let turn: Turn
    var onPlay: ((Turn) -> Void)?
    var onShow: ((Turn) -> Void)?

    var body: some View {
        let look = SpeakerFaces.look(for: turn, in: meeting.speakers)
        let colors = VoicePalette.voice(for: look)
        let mine = look.isMe
        HStack(alignment: .top, spacing: 9) {
            SpeakerAvatar.badge(look, size: 24)
            Button {
                if let onPlay { onPlay(turn) } else { onShow?(turn) }
            } label: {
                Text("“" + Self.excerpt(turn.text) + "”")
                    .font(.system(size: 14))
                    .lineSpacing(2)
                    .foregroundStyle(mine ? Paper.onColor : colors.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(mine ? colors.bubble : colors.bubble,
                                in: UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 14,
                                                           bottomTrailingRadius: 14, topTrailingRadius: 14,
                                                           style: .continuous))
            }
            .buttonStyle(.plain)
            .help(onPlay != nil ? "Play from here" : "Show in the conversation")
            if onPlay != nil {
                Label(Meeting.timestamp(turn.start), systemImage: "play.fill")
                    .labelStyle(TightLabel())
                    .font(.paperLabel)
                    .foregroundStyle(Paper.inkMuted)
                    .padding(.top, 7)
                    .fixedSize()
            } else {
                Text(Meeting.timestamp(turn.start))
                    .font(.paperLabel)
                    .monospacedDigit()
                    .foregroundStyle(Paper.inkMuted)
                    .padding(.top, 7)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Said at \(Meeting.timestamp(turn.start)): \(turn.text)")
    }

    /// A long turn, cut to about two lines around its start.
    static func excerpt(_ text: String, limit: Int = 170) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > limit else { return t }
        let cut = t.prefix(limit)
        let end = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<end]) + " …"
    }
}

// MARK: - Round the table

/// A stand-up's round the table: each person's face and name, their update under it.
struct RoundTable: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let lines: [String]
    let query: String
    var interactive = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let split = PersonLine.split(line)
                PersonBlock(meeting: meeting, owner: split.name, fallback: nil) {
                    EditableLine(text: split.text, enabled: interactive && !state.isBusy(meeting.id), onSave: { new in
                        let prefix = split.name.map { line.hasPrefix("**") ? "**\($0)**: " : "\($0): " } ?? ""
                        state.editNoteLine(meetingID: meeting.id, original: line, to: new.isEmpty ? "" : prefix + new)
                    }) {
                        Text(PageText.attributed(PersonLine.sentence(split.text), query: query))
                            .font(.paperBody)
                            .lineSpacing(3)
                            .foregroundStyle(Paper.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

// MARK: - Who does what

/// Your to-dos as one white list, then everyone else's under their face and
/// name; to-dos nobody took last.
struct PeopleColumn: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let notes: FrontPageNotes
    let query: String
    var interactive = true
    var onPlay: ((Turn) -> Void)?

    @State private var showsAll = false

    /// Everyone else's lines shown before "› N more".
    static let cap = 8

    var body: some View {
        let words = PageWords(language: meeting.info.language)
        let kind = meeting.info.notesKind.flatMap(MeetingKind.init(rawValue:)) ?? .general
        let (mine, others) = NotesColumns.split(notes.todos, userName: Prefs.userName)
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    SpeakerAvatar.badge(.me, size: 22)
                    Text(kind.isListening ? words.forYou : "You")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Paper.youText)
                }
                if mine.isEmpty {
                    Text(words.nothingForYou)
                        .font(.paperBody)
                        .foregroundStyle(Paper.inkMuted)
                        .padding(.leading, PersonBlock<EmptyView>.indent)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(mine.enumerated()), id: \.element.id) { i, item in
                            if i > 0 { Rectangle().fill(Paper.hairline).frame(height: 1).padding(.leading, 42) }
                            TodoTicket(meeting: meeting, item: item, mine: true, query: query, interactive: interactive,
                                       onPlay: onPlay, layout: .row)
                                .zIndex(Double(mine.count - i))
                        }
                    }
                    .background(Paper.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Paper.hairline))
                }
            }
            .zIndex(2)
            let groups = PersonLine.groups(others)
            let limit = showsAll || others.count <= Self.cap + 1 ? others.count : Self.cap
            ForEach(Array(groups.enumerated()), id: \.element.key) { g, group in
                let before = groups.prefix(g).reduce(0) { $0 + $1.items.count }
                let shown = Array(group.items.prefix(max(0, limit - before)))
                if !shown.isEmpty {
                    PersonBlock(meeting: meeting, owner: group.owner, fallback: words.noOneYet) {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                                TodoTicket(meeting: meeting, item: item, mine: false, query: query,
                                           interactive: interactive, onPlay: onPlay, layout: .plain)
                                    .zIndex(Double(shown.count - i))
                            }
                        }
                    }
                    .zIndex(Double(groups.count - g))
                }
            }
            if limit < others.count {
                MoreLine(text: "\(others.count - limit) more", open: false) {
                    withAnimation(.spring(duration: 0.3, bounce: 0)) { showsAll = true }
                }
            }
        }
    }
}

// MARK: - The meeting strip

/// The whole meeting in one line: who spoke when (each voice's colour),
/// marks where something was decided (◆), asked (?) or taken on (☐), the
/// topics' edges, and the playhead. Click plays from there; hover names the
/// nearest mark. Without a transcript it's the topics and marks on a plain
/// track; without audio it doesn't play.
struct MeetingStrip: View {
    struct Mark: Equatable {
        enum Kind: Equatable { case decided, open, todo }
        let seconds: Double
        let kind: Kind
        let text: String
    }

    let meeting: Meeting
    let marks: [Mark]
    let topics: [NoteTopic]
    @ObservedObject var player: MeetingPlayer
    let canPlay: Bool
    let onSeek: (Double) -> Void

    @State private var hover: CGFloat?

    static let height: CGFloat = 34

    private var duration: Double {
        max(meeting.info.duration, meeting.turns.last?.end ?? 0, marks.map(\.seconds).max() ?? 0, 1)
    }

    var body: some View {
        HStack(spacing: 10) {
            if canPlay {
                Button {
                    if player.isLoaded && player.isPlaying { player.pause() } else { onSeek(player.isLoaded ? player.currentTime : 0) }
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Paper.paper)
                        .frame(width: 26, height: 26)
                        .background(Paper.ink, in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.space, modifiers: [])
                .help(player.isPlaying ? "Pause (Space)" : "Play (Space)")
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            }
            VStack(spacing: 4) {
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .topLeading) {
                        Canvas { ctx, size in draw(&ctx, size) }
                        if player.isLoaded {
                            Capsule().fill(Paper.masthead)
                                .frame(width: 2, height: 24)
                                .offset(x: CGFloat(player.currentTime / duration) * w - 1, y: 6)
                        }
                        if let x = hover, let label = label(at: x, width: w) {
                            Text(label)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Paper.ink)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Paper.card, in: Capsule())
                                .overlay(Capsule().strokeBorder(Paper.hairline))
                                .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                                .fixedSize()
                                .offset(x: min(max(0, x - 60), max(0, w - 240)), y: -26)
                                .allowsHitTesting(false)
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { hover = p.x } else { hover = nil }
                    }
                    .onTapGesture { location in
                        guard canPlay else { return }
                        onSeek(snap(Double(location.x / w) * duration, width: w))
                    }
                }
                .frame(height: Self.height)
                // The start, each topic where it begins (when its name fits), the end.
                GeometryReader { geo in
                    let w = geo.size.width
                    ZStack(alignment: .topLeading) {
                        Text("0:00").monospacedDigit()
                        ForEach(Array(labels(width: w).enumerated()), id: \.offset) { _, label in
                            Text(label.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(width: label.width, alignment: .leading)
                                .offset(x: label.x)
                        }
                        Text(Meeting.timestamp(duration)).monospacedDigit()
                            .frame(width: w, alignment: .trailing)
                    }
                }
                .frame(height: 16)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Paper.inkMuted)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The meeting, \(meeting.durationText): \(marks.count) marked moments")
    }

    /// Topic names under the strip: from where the topic starts to just
    /// before the next one (or the end time), when at least a short word fits.
    private func labels(width: CGFloat) -> [(title: String, x: CGFloat, width: CGFloat)] {
        let ends: CGFloat = 56 // room for "0:00" and the end time
        var out: [(String, CGFloat, CGFloat)] = []
        for (i, t) in topics.enumerated() {
            let x = max(ends, CGFloat(t.start / duration) * width)
            let next = i + 1 < topics.count ? CGFloat(topics[i + 1].start / duration) * width : width - ends - 8
            let room = next - x - 10
            if room >= 44 { out.append((t.title, x, room)) }
        }
        return out
    }

    /// Marks closer than a mark's width become one: decided over taken on over asked.
    static func merged(_ marks: [Mark], width: CGFloat, duration: Double) -> [Mark] {
        func rank(_ k: Mark.Kind) -> Int { k == .decided ? 0 : k == .todo ? 1 : 2 }
        var out: [Mark] = []
        for m in marks.sorted(by: { $0.seconds < $1.seconds }) {
            if let last = out.last, CGFloat((m.seconds - last.seconds) / duration) * width < 12 {
                if rank(m.kind) < rank(last.kind) { out[out.count - 1] = m }
            } else {
                out.append(m)
            }
        }
        return out
    }

    /// A click near a mark plays from the mark.
    private func snap(_ seconds: Double, width: CGFloat) -> Double {
        let near = marks.min { abs($0.seconds - seconds) < abs($1.seconds - seconds) }
        if let near, abs(near.seconds - seconds) / duration * Double(width) < 8 { return near.seconds }
        return seconds
    }

    private func label(at x: CGFloat, width: CGFloat) -> String? {
        let s = Double(x / width) * duration
        if let near = marks.min(by: { abs($0.seconds - s) < abs($1.seconds - s) }),
           abs(near.seconds - s) / duration * Double(width) < 8 {
            return Meeting.timestamp(near.seconds) + "  " + Receipt.excerpt(near.text, limit: 48)
        }
        let topic = topics.last { $0.start <= s }
        return Meeting.timestamp(s) + (topic.map { "  " + $0.title } ?? "")
    }

    private func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let track = CGRect(x: 0, y: 12, width: size.width, height: 12)
        let shape = Path(roundedRect: track, cornerRadius: 6)
        ctx.fill(shape, with: .color(Paper.hairline.opacity(0.6)))
        // Who spoke when: each turn in its voice's colour.
        ctx.drawLayer { layer in
            layer.clip(to: shape)
            let looks = SpeakerFaces.looks(for: meeting.speakers)
            for turn in meeting.turns {
                let x0 = CGFloat(turn.start / duration) * size.width
                let x1 = max(x0 + 1, CGFloat(turn.end / duration) * size.width)
                let look = SpeakerFaces.look(for: turn, in: meeting.speakers, looks: looks)
                layer.fill(Path(CGRect(x: x0, y: track.minY, width: x1 - x0, height: track.height)),
                           with: .color(VoicePalette.voice(for: look).face.opacity(0.85)))
            }
            // Topic edges: a paper-coloured cut.
            for t in topics.dropFirst() {
                let x = CGFloat(t.start / duration) * size.width
                layer.fill(Path(CGRect(x: x - 1, y: track.minY, width: 2, height: track.height)), with: .color(Paper.paper))
            }
        }
        // Marks above the track; close ones merge into the one that matters most.
        for m in Self.merged(marks, width: size.width, duration: duration) {
            let x = CGFloat(m.seconds / duration) * size.width
            let r = CGRect(x: x - 5, y: 0, width: 10, height: 10)
            switch m.kind {
            case .decided:
                var p = Path()
                p.move(to: CGPoint(x: x, y: -1)); p.addLine(to: CGPoint(x: x + 6, y: 5))
                p.addLine(to: CGPoint(x: x, y: 11)); p.addLine(to: CGPoint(x: x - 6, y: 5)); p.closeSubpath()
                ctx.fill(p, with: .color(DecidedMark.fill))
                ctx.stroke(p, with: .color(Paper.ink.opacity(0.75)), lineWidth: 1.2)
            case .todo:
                let box = Path(roundedRect: r, cornerRadius: 2.5)
                ctx.fill(box, with: .color(Paper.card))
                ctx.stroke(box, with: .color(Paper.ink), lineWidth: 1.6)
            case .open:
                let c = Path(ellipseIn: r)
                ctx.fill(c, with: .color(Paper.card))
                ctx.stroke(c, with: .color(Paper.inkMuted), style: StrokeStyle(lineWidth: 1.5, dash: [2.2, 1.6]))
            }
        }
    }
}

/// Decided: a small yellow diamond with an ink edge, the same on the page and
/// on the strip. The yellow is the same in dark mode (a shape, not a
/// background for text); the edge keeps it visible on either paper.
struct DecidedMark: View {
    static let fill = PaperTones.markerBright.color

    var body: some View {
        let shape = Diamond()
        shape.fill(Self.fill)
            .overlay(shape.stroke(Paper.ink.opacity(0.75), lineWidth: 1.2))
            .frame(width: 11, height: 11)
    }

    struct Diamond: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
            p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.closeSubpath()
            return p
        }
    }
}

import EarlCore
import EarlAudio
import EarlLLM
import SwiftUI

// S-2: the brief page, a small front page about a meeting that hasn't happened
// yet. Same paper as the meeting page: masthead, the series name as the
// headline, Earl's note as the one focal point, then a few short columns and
// the back issues. With nothing coming it's the series page.

struct BriefPage: View {
    @EnvironmentObject private var state: AppState
    let key: String

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let brief = state.brief(forSeries: key, now: now)
            VStack(spacing: 0) {
                BriefMasthead(brief: brief, now: now)
                GeometryReader { geo in
                    // The meeting page's grid: the page on the left, a soft column of
                    // sources on the right (there the conversation, here the meetings).
                    let rail = brief.history.isEmpty ? 0
                        : min(MeetingDetail.conversationWidth, max(320, geo.size.width * 0.38))
                    HStack(spacing: 0) {
                        ScrollView {
                            BriefColumns(brief: brief, now: now,
                                         wide: geo.size.width - rail - 2 * Paper.Space.pageX >= 400)
                                .padding(.horizontal, Paper.Space.pageX)
                                .padding(.top, PageGrid.top)
                                .padding(.bottom, PageGrid.bottom)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .scrollIndicators(.automatic)
                        if rail > 0 {
                            Rectangle().fill(Paper.hairline).frame(width: 1)
                            SeriesMeetingsColumn(meetings: brief.history, kind: brief.kind).frame(width: rail)
                        }
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: brief.yours.map(\.id))
        }
        .paperBackground(.paper)
        .navigationTitle("")
    }
}

// MARK: - Masthead

/// "BRIEF · THURSDAY, OCTOBER 8 · 9:30 · IN 40 MIN · TEAMS", or on a series
/// page "SERIES · 6 MEETINGS SINCE SEP 25".
struct BriefMasthead: View {
    let brief: Brief
    let now: Date

    @State private var copied = false

    var body: some View {
        Masthead(text: Self.text(brief, now: now)) {
            if !SeriesAgenda.shown(brief).isEmpty {
                Button(copied ? "Copied" : "Copy as agenda") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(SeriesAgenda.markdown(brief), forType: .string)
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.6)); copied = false }
                }
                .buttonStyle(.plain)
                .font(.paperLabel)
                .foregroundStyle(Paper.inkMuted)
                .frame(minWidth: 110, alignment: .trailing)
                .help("Copies this agenda as Markdown, to paste into the invite or the chat")
            }
        }
    }

    static func text(_ brief: Brief, now: Date) -> String {
        if let event = brief.event {
            var parts = ["Brief", event.start.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                         CalendarMatcher.clock(event.start)]
            let relative = CalendarMatcher.relativeText(event, at: now)
            if relative != "tomorrow" { parts.append(relative) }
            if let app = BriefFormat.callApp(urls: event.urls) { parts.append(app) }
            return parts.joined(separator: " · ")
        }
        let n = brief.history.count
        var line = "Series · \(n == 1 ? "1 meeting" : "\(n) meetings")"
        if let first = brief.history.last?.info.startedAt {
            line += " since " + first.formatted(.dateTime.month(.abbreviated).day())
        }
        return line
    }
}

enum BriefFormat {
    /// The call app a meeting link points to.
    static func callApp(urls: [String]) -> String? {
        for url in urls {
            let host = URL(string: url)?.host?.lowercased() ?? ""
            if host.contains("teams.microsoft") || host.contains("teams.live") { return "Teams" }
            if host.hasSuffix("zoom.us") || host.contains(".zoom.") { return "Zoom" }
            if host == "meet.google.com" { return "Meet" }
            if host.contains("webex") { return "Webex" }
            if host.contains("slack.com") { return "Slack" }
            if host.contains("facetime.apple.com") { return "FaceTime" }
        }
        return nil
    }

    /// "Tue, Oct 6", for the back issues and hover hints.
    static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: - The page

private struct BriefColumns: View {
    @EnvironmentObject private var state: AppState
    let brief: Brief
    let now: Date
    let wide: Bool

    var body: some View {
        // S-4: headline, the last meeting, who's coming, then the agenda Earl
        // drafts from what's carried over, shaped by the series' kind.
        VStack(alignment: .leading, spacing: 0) {
            headline.padding(.bottom, 14)
            if !brief.people.isEmpty {
                BriefPeople(people: brief.people, listening: brief.kind.isListening).padding(.bottom, 24)
            }
            SeriesAgenda(brief: brief, now: now)
                .frame(maxWidth: 780, alignment: .leading)
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: PageGrid.subline) {
            Text(brief.title)
                .font(.paperHeadline)
                .tracking(-0.4)
                .lineLimit(3)
                .foregroundStyle(Paper.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let last = brief.lastMeeting {
                LastTimeLine(meeting: last, now: now) { state.selection = .meeting(last.id) }
            }
        }
    }
}

/// S-4: the next meeting's agenda, numbered, from what the series carries.
/// The parts and their order follow the kind: a working meeting leads with
/// what's still undecided, a one-to-one with what you owe each other, a
/// stand-up with the last round, a town hall with what was said (and no one's
/// to-dos to chase). Empty parts are left out; the numbers follow what's shown.
struct SeriesAgenda: View {
    @EnvironmentObject private var state: AppState
    let brief: Brief
    let now: Date

    enum Part: Equatable { case open, yours, waiting, round, points }

    static func parts(for kind: MeetingKind) -> [Part] {
        switch kind {
        case .general: [.open, .yours, .waiting]
        case .oneOnOne: [.yours, .waiting, .open]
        case .standup: [.round, .yours, .waiting]
        case .townHall, .talk: [.points, .yours, .open]
        }
    }

    static func title(_ part: Part, kind: MeetingKind) -> String {
        switch part {
        case .open: "Still open"
        case .yours: kind.isListening ? "Asked of you" : "Yours to bring"
        case .waiting: "Waiting on"
        case .round: "Last round"
        case .points: "Last time"
        }
    }

    static func shown(_ brief: Brief) -> [Part] {
        parts(for: brief.kind).filter { part in
            switch part {
            case .open: !brief.questions.isEmpty
            case .yours: !brief.yours.isEmpty
            case .waiting: !brief.others.isEmpty && !brief.kind.isListening
            case .round: !brief.rounds.isEmpty
            case .points: !brief.points.isEmpty
            }
        }
    }

    /// The agenda as Markdown, for "Copy as agenda".
    static func markdown(_ brief: Brief) -> String {
        var out = ["# \(brief.title)"]
        for (i, part) in shown(brief).enumerated() {
            out.append("\n## \(i + 1). \(title(part, kind: brief.kind))")
            switch part {
            case .open: out += brief.questions.map { "- \($0.text)" }
            case .yours: out += brief.yours.map { "- [ ] \($0.text)" }
            case .waiting: out += brief.others.map { "- \(AttendeeName.firstName($0.owner ?? "Someone")): \($0.text)" }
            case .round: out += brief.rounds.map { "- \($0)" }
            case .points: out += brief.points.map { "- \(NotesSections.bulletText($0))" }
            }
        }
        return out.joined(separator: "\n")
    }

    var body: some View {
        let parts = Self.shown(brief)
        VStack(alignment: .leading, spacing: 0) {
            if parts.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    EarlAvatar(size: 30)
                    EarlLine(lead: EarlVoice.whereThingsStand,
                             text: brief.lastMeeting == nil ? "First of these. I'll take notes."
                                 : "Nothing carried over. You go in clean.")
                }
            }
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(i + 1)")
                        .font(.system(size: 24, weight: .bold, design: .serif))
                        .foregroundStyle(Paper.inkMuted.opacity(0.7))
                        .frame(width: 40, alignment: .leading)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(Self.title(part, kind: brief.kind)).font(.paperTitle).foregroundStyle(Paper.ink)
                            if let note = note(part) {
                                Text(note).font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
                            }
                        }
                        lines(part)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 16)
                .overlay(alignment: .top) { Rectangle().fill(Paper.hairline).frame(height: 1) }
            }
        }
    }

    private func note(_ part: Part) -> String? {
        guard let last = brief.lastMeeting else { return nil }
        switch part {
        case .open, .round, .points: return "from " + EarlVoice.dayPhrase(last.info.startedAt, now: now)
        case .yours, .waiting: return nil
        }
    }

    @ViewBuilder
    private func lines(_ part: Part) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            switch part {
            case .open:
                ForEach(brief.questions) { q in
                    line(times: brief.times[q.id], word: "raised") {
                        Circle().strokeBorder(Paper.live, lineWidth: 2).frame(width: 10, height: 10).padding(.top, 4)
                    } text: { Text(q.text) }
                }
            case .yours:
                ForEach(brief.yours) { item in
                    line(times: brief.times[item.id], word: "said", meetingID: item.meetingID) {
                        Button { withAnimation(.easeOut(duration: 0.2)) { state.toggleTodo(item) } } label: {
                            TicketBox(checked: item.done)
                        }
                        .buttonStyle(.plain)
                        .help("Mark as done")
                    } text: { Text(item.text) }
                }
            case .waiting:
                ForEach(brief.others) { item in
                    let meeting = state.meeting(item.meetingID)
                    line(times: brief.times[item.id], word: "said", meetingID: item.meetingID) {
                        SpeakerAvatar.badge(item.owner.flatMap { TodoOwner.look(for: $0, in: meeting?.speakers ?? []) } ?? .voice(3),
                                            size: 20)
                    } text: {
                        Text("\(Text(AttendeeName.firstName(item.owner ?? "Someone")).fontWeight(.semibold)) · \(item.text)")
                    }
                }
            case .round:
                ForEach(Array(brief.rounds.enumerated()), id: \.offset) { _, round in
                    let split = PersonLine.split(NotesSections.bulletText(round))
                    let you = ActionItems.isMine(owner: split.name, userName: Prefs.userName)
                    line(times: nil, word: "") {
                        SpeakerAvatar.badge(you ? .me : split.name.flatMap { TodoOwner.look(for: $0, in: brief.lastMeeting?.speakers ?? []) } ?? .voice(3),
                                            size: 20)
                    } text: {
                        if let name = split.name {
                            Text("\(Text(you ? "You" : AttendeeName.firstName(name)).fontWeight(.semibold)) · \(PersonLine.sentence(split.text))")
                        } else {
                            Text(split.text)
                        }
                    }
                }
            case .points:
                ForEach(Array(brief.points.enumerated()), id: \.offset) { _, point in
                    line(times: nil, word: "") {
                        Circle().fill(Paper.inkMuted).frame(width: 5, height: 5).padding(.top, 7).frame(width: 18)
                    } text: { Text(NotesSections.bulletText(point)) }
                }
            }
        }
    }

    /// Mark, text, then "raised 3×" as a quiet note and the day it came from on hover.
    private func line(times: Int?, word: String, meetingID: String? = nil,
                      @ViewBuilder mark: () -> some View, text: () -> Text) -> some View {
        AgendaLine(times: times, word: word, meeting: meetingID.flatMap { state.meeting($0) },
                   onOpen: { state.selection = .meeting($0) }, mark: mark(), text: text())
    }
}

private struct AgendaLine<Mark: View>: View {
    let times: Int?
    let word: String
    let meeting: Meeting?
    let onOpen: (String) -> Void
    let mark: Mark
    let text: Text
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            mark.frame(width: 20, alignment: .center)
            (text + Text(times.map { "   \(word) \($0)×" } ?? "").font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Paper.inkMuted))
                .font(.system(size: 15))
                .foregroundStyle(Paper.ink)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let meeting {
                Button { onOpen(meeting.id) } label: {
                    Text(BriefFormat.shortDay(meeting.info.startedAt))
                        .font(.paperLabel)
                        .foregroundStyle(Paper.inkMuted)
                }
                .buttonStyle(.plain)
                .opacity(hovering ? 1 : 0)
                .help("Open the meeting it came from")
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// "Last time, Tuesday: Onboarding ships to 20 % on October 6", a quiet link.
private struct LastTimeLine: View {
    let meeting: Meeting
    let now: Date
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let day = EarlVoice.dayPhrase(meeting.info.startedAt, now: now)
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Last time, \(day): \(Text(meeting.info.headline ?? meeting.info.title).foregroundStyle(Paper.ink))")
                    .font(PageGrid.sublineFont)
                    .foregroundStyle(Paper.inkMuted)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Paper.inkMuted)
                    .opacity(hovering ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open the last meeting")
    }
}

/// Faces in a wrap; a small ear for voices Earl already knows.
private struct BriefPeople: View {
    let people: [BriefPerson]
    /// S-4: a town hall or a talk names no one: a crowd is a number.
    var listening = false

    /// More faces than this wrap into rows that push the agenda down; the rest are a count.
    static let limit = 8

    var body: some View {
        if listening || people.count > Self.limit * 3 {
            HStack(spacing: 8) {
                Image(systemName: "person.3").font(.system(size: 13, weight: .semibold))
                Text("\(people.count) invited")
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Paper.inkMuted)
            .help(people.map(\.name).joined(separator: ", "))
        } else {
            faces
        }
    }

    private var faces: some View {
        FlowLayout(spacing: 16, lineSpacing: 10) {
            ForEach(people.prefix(Self.limit)) { person in
                HStack(spacing: 7) {
                    SpeakerAvatar.badge(person.look, size: 26)
                    Text(AttendeeName.firstName(person.name))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Paper.ink)
                    if person.voiceKnown {
                        Image(systemName: "waveform")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Paper.inkMuted)
                            .accessibilityLabel("Voice known")
                    }
                }
                .fixedSize()
                .help(help(person))
            }
            if people.count > Self.limit {
                Text("+\(people.count - Self.limit)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Paper.inkMuted)
                    .help(people.dropFirst(Self.limit).map(\.name).joined(separator: ", "))
            }
        }
    }

    private func help(_ p: BriefPerson) -> String {
        var parts = [p.name]
        if p.spokeLastTime { parts.append("spoke last time") }
        if p.voiceKnown { parts.append("Earl knows the voice") }
        return parts.joined(separator: " · ")
    }
}

/// S-4: the series so far, in the soft right column: newest first down a
/// spine, each meeting's headline and, for a working meeting or a
/// one-to-one, what it decided; for a town hall or a talk, its first points.
/// Read top to bottom it says where the thing is heading.
private struct SeriesMeetingsColumn: View {
    @EnvironmentObject private var state: AppState
    let meetings: [Meeting]
    let kind: MeetingKind

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("So far").font(.paperTitle).foregroundStyle(Paper.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .frame(minHeight: 50)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(meetings.enumerated()), id: \.element.id) { i, m in
                        SeriesMeetingRow(meeting: m, kind: kind, first: i == 0, last: i == meetings.count - 1) {
                            state.selection = .meeting(m.id)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.automatic)
        }
        .paperBackground(.soft)
    }
}

/// One meeting on the spine: a dot, the date, the headline, and up to two
/// lines of what it decided (or said).
private struct SeriesMeetingRow: View {
    let meeting: Meeting
    let kind: MeetingKind
    let first: Bool
    let last: Bool
    let action: () -> Void
    @State private var hovering = false

    static let limit = 2

    var body: some View {
        let notes = FrontPageNotes.parse(meeting.summary, meetingID: meeting.id)
        let lines: [String] = switch kind {
        case .general, .oneOnOne: notes.decisions.map { NotesSections.bulletText($0) }
        case .townHall, .talk: notes.points.map { NotesSections.bulletText($0) }
        case .standup: []
        }
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                // The spine: a line through every dot, the newest filled.
                ZStack(alignment: .top) {
                    Rectangle().fill(Paper.hairline).frame(width: 2)
                        .padding(.top, first ? 8 : 0)
                        .frame(maxHeight: last ? 8 : .infinity, alignment: .top)
                    Circle()
                        .fill(first ? Paper.ink : Paper.paperSoft)
                        .overlay(Circle().strokeBorder(Paper.ink, lineWidth: 2))
                        .frame(width: 11, height: 11)
                        .padding(.top, 3)
                }
                .frame(width: 12)
                .frame(maxHeight: .infinity, alignment: .top)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(BriefFormat.shortDay(meeting.info.startedAt))
                        if meeting.info.duration > 0 { Text("· \(meeting.durationText)") }
                    }
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(Paper.inkMuted)
                    Text(meeting.info.headline ?? meeting.info.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Paper.ink)
                        .underline(hovering, color: Paper.inkMuted.opacity(0.5))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(lines.prefix(Self.limit).enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .top, spacing: 7) {
                            if kind.isListening {
                                Circle().fill(Paper.inkMuted).frame(width: 4, height: 4).padding(.top, 7).frame(width: 11)
                            } else {
                                DecidedMark().padding(.top, 3)
                            }
                            Text(line)
                                .font(.system(size: 13.5))
                                .foregroundStyle(Paper.ink.opacity(0.85))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.bottom, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(meeting.info.title)
    }
}

// MARK: - The toolbar

/// Where Record sits: "Record at 9:30" for the coming event, or the armed state.
struct BriefRecordButton: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var armed: ArmedRecorder
    let event: CalendarCandidate

    var body: some View {
        let now = Date()
        Group {
            if armed.isArmed(event) {
                Button { armed.cancel() } label: {
                    Label("Will record at \(CalendarMatcher.clock(event.start))", systemImage: "alarm.fill")
                        .labelStyle(TightLabel())
                }
                .buttonStyle(.paperSecondary)
                .help("Click to cancel. Earl records when the meeting starts, or when the call does.")
            } else {
                Button(CalendarMatcher.isOngoing(event, at: now) ? "Record"
                       : "Record at \(CalendarMatcher.clock(event.start))") { state.recordOrArm(event) }
                    .buttonStyle(.paperRecord)
                    .disabled(state.isRecording || state.isStarting)
                    .help(CalendarMatcher.isOngoing(event, at: now) ? "Start recording now"
                          : "Earl starts recording when the meeting starts, or when the call does")
            }
        }
        .fixedSize()
    }
}

// MARK: - Ways in

/// The meeting masthead's series link: "PRODUCT SYNC · 4 OF 6", with
/// "‹ previous · next ›" on hover.
struct SeriesMastheadLink: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    /// What it reads: the meeting's title, or nil for the series name. Outside
    /// a series the label is plain text.
    var label: String?
    @State private var hovering = false

    var body: some View {
        if let key = MeetingSeries.key(for: meeting), case let members = state.seriesMembers(key),
           members.count >= 2, let index = members.firstIndex(where: { $0.id == meeting.id }) {
            do {
                let number = members.count - index
                let older = members.indices.contains(index + 1) ? members[index + 1] : nil
                let newer = index > 0 ? members[index - 1] : nil
                HStack(spacing: 2) {
                    Button { state.selection = .series(key) } label: {
                        Text(label ?? MeetingSeries.displayName(members))
                            .underline(hovering, color: Paper.inkMuted)
                            .foregroundStyle(hovering ? Paper.ink : Paper.inkMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Meeting \(number) of \(members.count) in the series: what's still open, and every meeting")
                    // The separator to the date gives way to ‹ › on hover.
                    ZStack {
                        Text("·").foregroundStyle(Paper.inkMuted).opacity(hovering ? 0 : 1)
                        HStack(spacing: 4) {
                            chevron("chevron.left", to: older, help: "Previous in the series")
                            chevron("chevron.right", to: newer, help: "Next in the series")
                        }
                        .opacity(hovering ? 1 : 0)
                    }
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
            }
        } else if let label {
            HStack(spacing: 6) {
                Text(label)
                Text("·")
            }
        }
    }

    @ViewBuilder
    private func chevron(_ symbol: String, to target: Meeting?, help: String) -> some View {
        Button { if let target { state.selection = .meeting(target.id) } } label: {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Paper.inkMuted)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target == nil)
        .opacity(target != nil ? 1 : 0.35)
        .help(help)
    }
}

/// Under the next meeting in the menu bar: Earl's lead and "Open brief".
struct MenuBarBriefLine: View {
    let brief: Brief
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(brief.lead)
                .font(.paperBody)
                .foregroundStyle(Paper.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            // The same quiet link as the sidebar card, not a second big button
            // next to Record.
            BriefCardLink(open: nil, action: onOpen)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }
}

extension Brief {
    /// The sidebar card's line: "2 of yours open", or nothing but "Brief".
    var cardLine: String? {
        yours.isEmpty ? nil : "\(yours.count) of yours open"
    }
}

/// "2 of yours open · Brief →" on the next-meeting card.
struct BriefCardLink: View {
    let open: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let open {
                    Text(open + " ·").foregroundStyle(Paper.inkMuted)
                }
                Text("Brief").foregroundStyle(Paper.ink).underline(hovering, color: Paper.inkMuted)
                Image(systemName: "arrow.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Paper.ink)
            }
            .font(.paperLabel)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("What's still open from the last meetings of this series")
    }
}

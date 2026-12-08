import EarlCore
import EarlAudio
import EarlLLM
import SwiftUI

// U-2: the meeting's front page. A headline that says what happened, the cast,
// Earl's briefing, then what was decided and who does what; the rest behind
// "Full summary". The conversation runs beside it (Conversation.swift).

// MARK: - Notes, sorted for the page

/// A meeting's notes (summary.md) sorted into the parts of the front page.
struct FrontPageNotes: Equatable {
    struct Section: Equatable {
        var title: String
        var bullets: [String]
    }

    typealias Kind = NotesSections.Kind // S-1: since; K-1: points, answered

    var summary: [String] = []
    /// S-1: what moved since the last meeting of the series.
    var since: [String] = []
    var decisions: [String] = []
    var open: [String] = []
    /// K-1: a town hall's announcements, a talk's key points.
    var points: [String] = []
    /// K-1: questions asked, with the answers given.
    var answered: [String] = []
    /// A stand-up's round the table: one "Name: update" line per person.
    var rounds: [String] = []
    /// Every checkbox line, in any section.
    var todos: [ActionItem] = []
    /// Sections the page has no place for, kept for the full summary.
    var other: [Section] = []

    var isEmpty: Bool {
        summary.isEmpty && decisions.isEmpty && open.isEmpty && todos.isEmpty && other.isEmpty && since.isEmpty
            && points.isEmpty && answered.isEmpty && rounds.isEmpty
    }

    /// "Round the table", "Runde": per-person updates, not a summary to read as one paragraph.
    static func isRoundTable(_ heading: String) -> Bool {
        let h = heading.lowercased()
        return h.contains("round the table") || h.contains("runde")
    }

    /// Headings are asked for in English, but older notes and some models
    /// write them in the meeting's language (E-1: the rules live in NotesSections).
    static func kind(of heading: String) -> Kind { NotesSections.kind(of: heading) }

    static func parse(_ markdown: String, meetingID: String) -> FrontPageNotes {
        var notes = FrontPageNotes()
        var kind = Kind.summary
        var inRounds = false
        for (index, raw) in markdown.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#") {
                let heading = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                kind = Self.kind(of: heading)
                inRounds = kind == .summary && isRoundTable(heading)
                if kind == .other { notes.other.append(Section(title: heading, bullets: [])) }
                continue
            }
            if let item = ActionItems.parseLine(raw, meetingID: meetingID, index: index) {
                notes.todos.append(item)
                continue
            }
            let text = bulletText(line)
            guard !text.isEmpty else { continue }
            switch kind {
            case .summary:
                if inRounds { notes.rounds.append(text) } else { notes.summary.append(text) }
            case .decisions: notes.decisions.append(text)
            case .open: notes.open.append(text)
            case .since: notes.since.append(text) // S-1
            case .points: notes.points.append(text) // K-1
            case .answered: notes.answered.append(text) // K-1
            case .actions:
                // A to-do without a checkbox: keep it, as a plain line.
                if notes.other.last?.title != "Action items" { notes.other.append(Section(title: "Action items", bullets: [])) }
                notes.other[notes.other.count - 1].bullets.append(text)
            case .other:
                if notes.other.isEmpty { notes.other.append(Section(title: "Notes", bullets: [])) }
                notes.other[notes.other.count - 1].bullets.append(text)
            }
        }
        return notes
    }

    /// "- text", "* text", "• text", "1. text" → "text"; other lines as they are.
    static func bulletText(_ line: String) -> String { NotesSections.bulletText(line) }

    /// Earl's briefing: the first summary bullets as one short paragraph, two
    /// or three sentences. `count` says how many bullets it used.
    static func briefing(_ bullets: [String], limit: Int = 170) -> (text: String, count: Int) {
        var sentences: [String] = []
        var length = 0
        for bullet in bullets.prefix(3) {
            let sentence = bullet.last.map { ".!?…".contains($0) } == true ? bullet : bullet + "."
            if !sentences.isEmpty && length + sentence.count > limit { break }
            sentences.append(sentence)
            length += sentence.count + 1
        }
        return (sentences.joined(separator: " "), sentences.count)
    }
}

// MARK: - Who a to-do belongs to, and where it was said

enum FrontPageMatch {
    /// The speaker an action item's owner names: "Speaker 2", a full name, or
    /// a first name that only one speaker has.
    static func speaker(for owner: String, in speakers: [Speaker]) -> Speaker? {
        let o = ActionItems.normalize(owner)
        if o.hasPrefix("speaker "), let n = Int(o.dropFirst("speaker ".count)) {
            return speakers.first { $0.number == n && ($0.name ?? "").isEmpty }
        }
        let named = speakers.filter { !($0.name ?? "").isEmpty }
        if let exact = named.first(where: { ActionItems.normalize($0.name ?? "") == o }) { return exact }
        let first = String(o.split(separator: " ").first ?? "")
        let byFirst = named.filter { ActionItems.normalize(AttendeeName.firstName($0.name ?? "")) == first }
        return byFirst.count == 1 ? byFirst[0] : nil
    }

    /// The turn a to-do was most likely agreed in: the one sharing the most
    /// of its longer words, when it shares at least half of them (and two).
    /// Nothing is better than a wrong moment, so the bar is high.
    static func sourceTurn(for task: String, in turns: [Turn]) -> Turn? {
        let words = significantWords(task)
        guard words.count >= 2 else { return nil }
        var best: (turn: Turn, shared: Int)?
        for turn in turns {
            let shared = words.intersection(significantWords(turn.text)).count
            if shared > (best?.shared ?? 0) { best = (turn, shared) }
        }
        guard let best, best.shared >= 2, Double(best.shared) / Double(words.count) >= 0.5 else { return nil }
        return best.turn
    }

    private static func significantWords(_ text: String) -> Set<String> {
        Set(ActionItems.normalize(text).split(separator: " ").map(String.init).filter { $0.count >= 4 && !stopWords.contains($0) })
    }

    private static let stopWords: Set<String> = [
        "with", "that", "this", "from", "have", "will", "into", "about", "them", "they", "their", "there", "what",
        "when", "then", "than", "also", "just", "some", "before", "after", "does", "make", "sure",
        "eine", "einen", "einem", "einer", "nicht", "noch", "oder", "aber", "dass", "wird", "werden", "sind", "bitte",
    ]
}

// MARK: - The cast

/// One face in the cast row.
struct CastMember: Identifiable, Equatable {
    enum Label: Equatable {
        /// A confirmed or remembered name, or "You" / "Them".
        case name(String)
        /// Earl's guess, shown with a "?".
        case guess(String)
        /// "Speaker 3", in a dashed tag.
        case unnamed(String)
    }

    var id: String
    var look: AvatarLook
    var label: Label
    var isYou: Bool
    /// The voice behind it, when voices were separated.
    var speakerID: String?
    /// The full name, for the tooltip.
    var help: String?

    /// Everyone who spoke, in order of first speech (the voice colour order).
    static func cast(turns: [Turn], speakers: [Speaker]) -> [CastMember] {
        let looks = SpeakerFaces.looks(for: speakers)
        var seen = Set<String>()
        var out: [CastMember] = []
        let names = speakers.compactMap(\.name).filter { !$0.isEmpty }
        for turn in turns.sorted(by: { $0.start < $1.start }) {
            let key = turn.speakerID ?? turn.speaker
            guard seen.insert(key).inserted else { continue }
            let look = SpeakerFaces.look(for: turn, in: speakers, looks: looks)
            if Speaker.isMe(turn, in: speakers) {
                out.append(CastMember(id: key, look: look, label: .name("You"), isYou: true, speakerID: turn.speakerID))
                continue
            }
            let speaker = speakers.first { $0.id == turn.speakerID }
            let display = Speaker.displayName(for: turn, in: speakers)
            let label: Label
            if let speaker, let name = speaker.name, !name.isEmpty {
                // First names keep the row short, unless two people share one.
                let first = AttendeeName.firstName(name)
                let short = names.filter { AttendeeName.firstName($0) == first }.count > 1 ? name : first
                label = speaker.isGuess ? .guess(short) : .name(short)
            } else if speaker != nil, display.hasPrefix("Speaker ") {
                label = .unnamed(display)
            } else {
                label = .name(display)
            }
            let help = speaker?.isGuess == true ? "Guessed: " + (speaker?.evidence ?? "from the conversation")
                : speaker?.recognisedHelp ?? speaker?.name
            out.append(CastMember(id: key, look: look, label: label, isYou: false, speakerID: speaker?.id, help: help))
        }
        return out
    }
}

// MARK: - Text

enum PageText {
    /// Where a search matches: a warm tan, since yellow means "decided".
    static let findHighlight = Paper.ticketDash

    /// Inline Markdown (models write **bold**), with the search query marked.
    static func attributed(_ s: String, query: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var text = (try? AttributedString(markdown: s, options: options)) ?? AttributedString(s)
        highlight(&text, query: query)
        return text
    }

    static func highlight(_ text: inout AttributedString, query: String) {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        var searchRange = text.startIndex..<text.endIndex
        while let range = text[searchRange].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[range].backgroundColor = findHighlight
            text[range].foregroundColor = Paper.ink // also inside your blue bubbles
            searchRange = range.upperBound..<text.endIndex
        }
    }

    static func matches(_ s: String, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        return !query.isEmpty && s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}

/// The highlighter under a decision: the lower part of each line, like a
/// marker pen (The One Yellow Rule).
struct MarkerRenderer: TextRenderer {
    var color: Color

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            let b = line.typographicBounds.rect
            let rect = CGRect(x: b.minX - 1, y: b.minY + b.height * 0.52, width: b.width + 2, height: b.height * 0.44)
            ctx.fill(Path(rect), with: .color(color))
            ctx.draw(line)
        }
    }
}

/// Section names in the meeting's language: the notes are written in it.
struct PageWords {
    var decided = "Decided"
    var stillOpen = "Still open"
    var yourTodos = "Your to-dos"
    var everyoneElse = "Everyone else"
    // K-1: listening kinds.
    var announced = "Announced"
    var worthKeeping = "Worth remembering"
    var answered = "Asked and answered"
    var forYou = "For you"
    var roundTable = "Round the table"
    var nothingForYou = "Nothing for you this time."
    /// Over to-dos the notes give no one.
    var noOneYet = "No one yet"

    init(language: String?) {
        if language == "de" {
            decided = "Entschieden"
            stillOpen = "Noch offen"
            yourTodos = "Deine To-dos"
            everyoneElse = "Alle anderen"
            announced = "Angekündigt"
            worthKeeping = "Zum Merken"
            answered = "Gefragt und beantwortet"
            forYou = "Für dich"
            roundTable = "Reihum"
            nothingForYou = "Diesmal nichts für dich."
            noOneYet = "Noch niemand"
        }
    }

    /// K-1: the title over a town hall's announcements or a talk's key points.
    func points(_ kind: MeetingKind) -> String { kind == .townHall ? announced : worthKeeping }
}

// MARK: - The page

struct FrontPage: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let job: Job?
    let query: String
    /// Two columns fit.
    let wide: Bool
    /// The widest the page reads; nil fills the column.
    var measure: CGFloat?
    /// How it was recorded and its files, at the foot of the page.
    @Binding var detailsOpen: Bool
    @Binding var editingTitle: Bool
    /// Plays from a turn; nil without audio.
    var onPlay: ((Turn) -> Void)?
    /// W-1: plays a few seconds of a turn, for who's who; nil without audio.
    var onClip: ((Turn, Double) -> Void)?

    /// False until the page has appeared, so it can settle in, slot by slot.
    /// Already settled for the demo's snapshots.
    @State private var settled = DemoMode.isActive
    @State private var arrival = NotesArrival()

    private var liveNotes: Summarizer.Result? {
        guard let job, job.step == .summarizing, !job.liveText.isEmpty else { return nil }
        return Summarizer.parse(job.liveText)
    }

    private var notesText: String { liveNotes?.markdown ?? (job == nil ? meeting.summary : "") }

    var body: some View {
        let notes = PageMemo.notes(notesText, meetingID: meeting.id)
        let failed = job == nil && meeting.info.status == .failed
        // The people and Earl's question wait until the conversation is in.
        let heard = job?.step != .transcribing && job?.step != .queued && !meeting.turns.isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HeadlineBlock(meeting: meeting, headline: liveNotes?.headline ?? meeting.info.headline,
                              small: failed, editing: $editingTitle)
                    .padding(.bottom, 14)
                    .settleIn(0, settled)
                if heard {
                    CastRow(meeting: meeting, interactive: job == nil)
                        .padding(.bottom, 18)
                        .settleIn(1, settled)
                }
                // E-1: renames patch the notes in place, so no "names changed" notice.
                lead(notes, failed: failed)
                    .padding(.bottom, 26)
                    .settleIn(2, settled)
                    .environment(\.notesArrival, arrival)
                if heard {
                    // W-1, after "In short": the summary leads, Earl's question follows.
                    WhosWhoCard(meeting: meeting, interactive: job == nil, onClip: onClip).id(meeting.id)
                        .settleIn(3, settled)
                }
                if !notes.since.isEmpty { // S-1
                    SinceLastTime(meeting: meeting, items: notes.since, query: query, interactive: job == nil)
                        .padding(.bottom, 30)
                        .settleIn(3, settled)
                }
                if !notes.isEmpty {
                    NotesColumns(meeting: meeting, notes: notes, query: query, wide: wide,
                                 interactive: job == nil, onPlay: onPlay)
                        .id(meeting.id) // a group opened on one meeting stays closed on the next
                        .settleIn(4, settled)
                }
                if job == nil {
                    DetailsSection(meeting: meeting, open: $detailsOpen)
                        .padding(.top, notes.isEmpty ? 4 : 34)
                        .settleIn(5, settled)
                }
            }
            .frame(maxWidth: measure.map { $0 - 2 * Paper.Space.pageX } ?? .infinity, alignment: .leading)
            .padding(.horizontal, Paper.Space.pageX)
            .padding(.top, 22)
            .padding(.bottom, 34)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.automatic)
        // Opening a meeting, the page settles in top to bottom. Fresh notes,
        // and Earl also writes out his "In short —"; watched as they finish,
        // only the writing plays.
        .onAppear {
            if job == nil && state.takeFreshNotes(meeting.id) {
                arrive(whole: true)
            } else if !settled {
                DispatchQueue.main.async { settled = true }
            }
        }
        .onChange(of: job == nil) { _, done in
            if done && state.takeFreshNotes(meeting.id) { arrive(whole: false) }
        }
        .askEarl(meeting: meeting, enabled: job == nil && meeting.hasContent, onPlay: onPlay) // S-3
        // E-1, W-1: toasts at the top of the column, clear of Ask Earl's field and drawer.
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                NotesUndoToast(meetingID: meeting.id)
                VoicePropagationToastView(meetingID: meeting.id)
            }
            .padding(.top, 14)
        }
    }

    private func arrive(whole: Bool) {
        if whole { settled = false }
        arrival.inked = false
        DispatchQueue.main.async {
            settled = true
            arrival.inked = true
            arrival.nod += 1
        }
    }

    /// What sits under the cast: Earl's briefing, or what he's doing, or what went wrong.
    @ViewBuilder
    private func lead(_ notes: FrontPageNotes, failed: Bool) -> some View {
        if let job {
            ProcessingCard(meeting: meeting, job: job)
        } else if failed {
            FailedCard(meeting: meeting)
        } else if !notes.summary.isEmpty {
            let briefing = FrontPageNotes.briefing(notes.summary)
            let rest = Array(notes.summary.dropFirst(briefing.count))
            BriefingCard(text: briefing.text, query: query, onEdit: { new in // E-1
                state.editBriefing(meetingID: meeting.id, bullets: Array(notes.summary.prefix(briefing.count)), to: new)
            }) {
                if !rest.isEmpty {
                    BriefingMore(meeting: meeting, bullets: rest, query: query, interactive: job == nil)
                        .id(meeting.id)
                }
            }
        } else if !meeting.summary.isEmpty {
            EmptyView()
        } else if !Prefs.summariesEnabled {
            BriefingCard(lead: EarlVoice.nothingYet, text: "Notes are turned off. You can turn them on in Settings.")
        } else if !meeting.turns.isEmpty {
            BriefingCard(lead: EarlVoice.nothingYet, text: "I haven't written the notes for this one.") {
                Button("Write the notes") { state.resummarize(meeting.id) }
                    .buttonStyle(.paperPrimary)
                    .disabled(state.isBusy(meeting.id))
            }
        } else {
            BriefingCard(lead: EarlVoice.nothingYet, text: emptyText) {
                if meeting.hasAudio {
                    Button("Transcribe again") { state.retranscribe(meeting.id) }
                        .buttonStyle(.paperSecondary)
                        .disabled(state.isBusy(meeting.id))
                }
            }
        }
    }

    /// A recording with no words in it: say what likely happened, plainly.
    private var emptyText: String {
        let d = meeting.info.duration
        if d > 0 && d < 60 { return "This recording is \(meeting.durationText) long, and I didn't hear anyone speak." }
        return meeting.hasAudio ? "I didn't hear anyone speak in this recording."
            : "Nothing was said, and the recording is gone, so there's nothing to listen back to."
    }
}

/// "› 3 more points" and friends: one quiet line that opens or closes something in place.
struct MoreLine: View {
    var text: String
    /// A chevron that turns when open, for lines that toggle.
    var open: Bool?
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(open == true ? 90 : 0))
                Text(text).font(.system(size: 14))
            }
            .foregroundStyle(hovering ? Paper.ink : Paper.inkMuted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.top, 2)
        .animation(.easeOut(duration: 0.18), value: open)
    }
}

/// The summary points past Earl's paragraph, inside his card: closed, one
/// line; open, the points, with the same line to close them. A search that
/// matches one of them opens them.
struct BriefingMore: View {
    let meeting: Meeting
    let bullets: [String]
    var query = ""
    var interactive = true

    @State private var open = false

    var body: some View {
        let found = bullets.contains { PageText.matches($0, query: query) }
        let shown = open || found
        VStack(alignment: .leading, spacing: 8) {
            if shown {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(bullets.enumerated()), id: \.offset) { _, b in
                        EditableBullet(meetingID: meeting.id, raw: b, display: PageText.attributed(b, query: query),
                                       enabled: interactive) // E-1
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if !found {
                MoreLine(text: open ? "Fewer points" : bullets.count == 1 ? "1 more point" : "\(bullets.count) more points",
                         open: open) {
                    withAnimation(.spring(duration: 0.3, bounce: 0)) { open.toggle() }
                }
            }
        }
    }
}

/// The foot of every meeting: how it was recorded and its files, one line
/// until you open it.
struct DetailsSection: View {
    let meeting: Meeting
    @Binding var open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(Paper.hairline).frame(height: 1)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                MoreLine(text: "Details", open: open) {
                    withAnimation(.spring(duration: 0.3, bounce: 0)) { open.toggle() }
                }
                if !open, let line = summaryLine {
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(Paper.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            if open {
                MeetingDetailsTab(meeting: meeting)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// What the details hold, in a few words: "Zoom · English · 2 files kept".
    private var summaryLine: String? {
        var parts: [String] = []
        if let app = meeting.info.callApp {
            parts.append(CallApps.shortName(name: app, bundleID: meeting.info.callAppBundleID))
        }
        if let language = meeting.info.language { parts.append(Prefs.languageName(language)) }
        parts.append(meeting.hasAudio ? "Audio kept" : "No audio kept")
        return parts.count > 1 ? parts.joined(separator: " · ") : nil
    }
}

// MARK: - Headline

/// The headline, and the meeting's title under it when they differ. "Edit"
/// appears on hover and opens the title for renaming. E-1: a separate
/// headline is edited in place (double-click, or its pencil on hover).
struct HeadlineBlock: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let headline: String?
    /// The failed page's quieter headline.
    var small = false
    @Binding var editing: Bool

    @State private var title = ""
    @State private var hovering = false
    @FocusState private var focused: Bool
    @State private var editingHeadline = false // E-1
    @State private var hoveringHeadline = false // E-1

    private var canEdit: Bool { !state.isBusy(meeting.id) }

    /// A default title ("Meeting Oct 8, 2026 at 11:30") only repeats the date
    /// line; it reads "Untitled call", as in the sidebar.
    private var shownHeadline: String {
        headline ?? (meeting.info.titleIsDefault ? "Untitled call" : meeting.info.title)
    }
    private var showsTitleLine: Bool { headline != nil && headline != meeting.info.title }

    /// 34 pt as designed; a long headline (real ones run to 90 characters)
    /// steps down so it stays within three lines beside the conversation.
    private var size: CGFloat {
        if small { return 26 }
        return shownHeadline.count > 64 ? 29 : shownHeadline.count > 48 ? 31 : 34
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PageGrid.subline) {
            if editing && !showsTitleLine {
                titleField.font(.paperHeadline(size: size))
            } else if editingHeadline, let headline { // E-1
                NoteField(original: headline, font: .paperHeadline(size: size), lineSpacing: 1,
                          hint: "Return saves · Esc cancels · empty shows the title") { new in
                    editingHeadline = false
                    if let new, new != headline { state.editHeadline(meetingID: meeting.id, to: new) }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    // "20 %" stays on one line.
                    Text(shownHeadline.replacingOccurrences(of: " %", with: "\u{00A0}%"))
                        .font(.paperHeadline(size: size))
                        .tracking(-0.4)
                        .lineSpacing(1)
                        .lineLimit(3)
                        .foregroundStyle(Paper.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(shownHeadline) // the whole of a headline cut at three lines
                    if showsTitleLine && canEdit { // E-1
                        EditPencil(visible: hoveringHeadline) { editingHeadline = true }
                    }
                }
                .pencilGutter(showsTitleLine && canEdit)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { // E-1: the headline, or the title standing in for it
                    guard canEdit else { return }
                    if showsTitleLine { editingHeadline = true } else { editing = true }
                }
                .onHover { hoveringHeadline = $0 }
            }
            // The subline only when it says something: the title being
            // renamed, or who was invited when no one spoke.
            if (showsTitleLine && editing) || meta != nil {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if showsTitleLine && editing {
                        titleField.font(PageGrid.sublineFont)
                    } else if let meta {
                        Text(meta)
                            .font(PageGrid.sublineFont)
                            .foregroundStyle(Paper.inkMuted)
                            .lineLimit(1)
                            .help(meeting.info.attendeeNames.joined(separator: ", "))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onAppear { title = meeting.info.title }
        .onChange(of: meeting.info.title) { _, new in if !focused { title = new } }
        .onChange(of: editing) { _, on in
            if on {
                title = meeting.info.title
                focused = true
            }
        }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { commit() }
        }
    }

    /// Under the headline: who was invited, only when there's no cast row to
    /// show them. The title lives in the masthead, so it's never said twice.
    private var meta: String? {
        guard meeting.turns.isEmpty else { return nil }
        return meeting.info.attendeeLine.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    private var titleField: some View {
        TextField("Title", text: $title, axis: .vertical)
            .textFieldStyle(.plain)
            .foregroundStyle(Paper.ink)
            .focused($focused)
            .onSubmit { focused = false }
            .onExitCommand {
                title = meeting.info.title
                focused = false
            }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        if title != meeting.info.title { state.rename(meeting.id, to: title) }
    }
}

// MARK: - Cast

/// A face and a name per voice. A guess shows "?": clicking asks inline
/// whether it's that person. Everyone else opens the naming popover.
struct CastRow: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    var interactive = true

    @State private var asking: String?
    @State private var naming: String?
    @State private var showAll = false

    static let visible = 6

    var body: some View {
        let cast = CastMember.cast(turns: meeting.turns, speakers: meeting.speakers)
        let shown = showAll || cast.count <= Self.visible ? cast : Array(cast.prefix(Self.visible))
        VStack(alignment: .leading, spacing: 12) {
            FlowLayout(spacing: 14, lineSpacing: 8) {
                ForEach(shown) { member in chip(member) }
                if shown.count < cast.count {
                    Button { showAll = true } label: {
                        Text("+\(cast.count - shown.count)")
                            .font(.paperLabel)
                            .foregroundStyle(Paper.ink)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 2)
                            .background(Paper.hairline.opacity(0.7), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(cast.dropFirst(Self.visible).map(Self.name).joined(separator: ", "))
                }
            }
            if let id = asking, let speaker = meeting.speakers.first(where: { $0.id == id }), speaker.isGuess {
                question(speaker)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: asking)
    }

    static func name(_ member: CastMember) -> String {
        switch member.label {
        case .name(let n), .unnamed(let n): n
        case .guess(let n): n + "?"
        }
    }

    @ViewBuilder
    private func chip(_ member: CastMember) -> some View {
        let unconfirmed = if case .guess = member.label { true } else { false }
        let content = HStack(spacing: 6) {
            SpeakerAvatar.badge(member.look, size: 24, unconfirmed: unconfirmed)
            switch member.label {
            case .name(let n):
                Text(n).font(.system(size: 14, weight: .semibold)).foregroundStyle(member.isYou ? Paper.youText : Paper.ink)
            case .guess(let n):
                Text(n + "?").font(.system(size: 14, weight: .semibold)).foregroundStyle(Paper.ink)
            case .unnamed(let n):
                SpeakerTag(name: n)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .help(member.help ?? "")
        if interactive, let id = member.speakerID, !member.isYou {
            Button {
                if unconfirmed { asking = asking == id ? nil : id } else { naming = id }
            } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(get: { naming == id }, set: { if !$0 { naming = nil } }),
                         arrowEdge: .bottom) {
                    SpeakerNamePopover(meeting: meeting, speakerID: id) { naming = nil }
                }
        } else {
            content
        }
    }

    /// "Is this Sarah Chen from the invite?" with Yes / Someone else.
    private func question(_ speaker: Speaker) -> some View {
        let guess = speaker.name ?? ""
        let attendee = (meeting.info.attendees ?? []).first { a in
            !a.isMe && (a.name.caseInsensitiveCompare(guess) == .orderedSame
                        || AttendeeName.firstName(a.name).caseInsensitiveCompare(guess) == .orderedSame)
        }
        let full = attendee?.name ?? guess
        return HStack(spacing: 12) {
            EarlAvatar(size: 26)
            Text("Is this \(Text(full).bold())\(attendee == nil ? "?" : " from the invite?")")
                .font(.paperBody)
                .foregroundStyle(Paper.ink)
                .help(speaker.evidence.map { "Earl heard: \($0)" } ?? "")
            Spacer(minLength: 8)
            Button("Yes") {
                if full != guess {
                    state.renameSpeaker(meetingID: meeting.id, speakerID: speaker.id, name: full)
                } else {
                    state.confirmSpeaker(meetingID: meeting.id, speakerID: speaker.id)
                }
                asking = nil
            }
            .buttonStyle(.paperPrimary)
            Button("Someone else") {
                asking = nil
                naming = speaker.id
            }
            .buttonStyle(.paperSecondary)
        }
        .disabled(state.isBusy(meeting.id))
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Paper.paperSoft, in: RoundedRectangle(cornerRadius: Paper.Radius.card, style: .continuous))
    }
}

/// Lays chips out in rows, wrapping when the width runs out.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: min(width, proposal.width ?? width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty && needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Earl's cards

/// Earl's briefing: "In short —" and a short paragraph, on a white card.
struct BriefingCard<Actions: View>: View {
    var lead: String = EarlVoice.inShort
    var text: String
    var query = ""
    /// E-1: the paragraph can be edited in place.
    var onEdit: ((String) -> Void)?
    @ViewBuilder var actions: Actions

    @State private var editing = false // E-1
    @State private var hovering = false // E-1
    @Environment(\.notesArrival) private var arrival

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            EarlAvatar(size: 34, nod: arrival.nod)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(lead).font(.earlVoice(size: 19)).foregroundStyle(Paper.ink)
                            .modifier(PenStroke(written: arrival.inked))
                        Spacer(minLength: 0)
                        if onEdit != nil && !editing { // E-1: on the lead's line, where there's room
                            EditPencil(visible: hovering) { editing = true }
                        }
                    }
                    if let onEdit, editing { // E-1
                        NoteField(original: text, font: .paperLede, lineSpacing: 4) { new in
                            editing = false
                            if let new, new != text { onEdit(new) }
                        }
                    } else if onEdit != nil {
                        paragraph.onTapGesture(count: 2) { editing = true }
                    } else {
                        paragraph.textSelection(.enabled)
                    }
                }
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(Paper.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Paper.hairline))
        .onHover { hovering = $0 } // E-1
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var paragraph: some View {
        Text(PageText.attributed(text, query: query))
            .font(.paperLede)
            .lineSpacing(4)
            .foregroundStyle(Paper.ink)
            .fixedSize(horizontal: false, vertical: true)
            // Once the lead-in is written, the briefing comes up under it.
            .opacity(arrival.inked ? 1 : 0)
            .animation(arrival.inked ? .easeOut(duration: 0.25).delay(0.3) : nil, value: arrival.inked)
    }
}

// MARK: - Notes arriving

/// When fresh notes arrive: whether Earl has written his lead-in yet, and a
/// count that makes him nod.
struct NotesArrival: Equatable {
    var inked = true
    var nod = 0
}

private struct NotesArrivalKey: EnvironmentKey {
    static let defaultValue = NotesArrival()
}

extension EnvironmentValues {
    var notesArrival: NotesArrival {
        get { self[NotesArrivalKey.self] }
        set { self[NotesArrivalKey.self] = newValue }
    }
}

/// Earl's handwriting appearing left to right, as if he were writing it.
/// With Reduce Motion it fades in instead.
struct PenStroke: ViewModifier {
    let written: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content
                .opacity(written ? 1 : 0)
                .animation(written ? .easeOut(duration: 0.3) : nil, value: written)
        } else {
            content.mask(alignment: .leading) {
                Rectangle()
                    .scaleEffect(x: written ? 1 : 0, anchor: .leading)
                    .animation(written ? .timingCurve(0.45, 0, 0.2, 1, duration: 0.42) : nil, value: written)
            }
        }
    }
}

/// Part of a meeting's page settling in, top to bottom, when it opens: each
/// block rises a few points out of a soft blur, a beat after the one above.
/// Only opacity with Reduce Motion.
private struct SettleIn: ViewModifier {
    let index: Int
    let settled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let moving = !settled && !reduceMotion
        content
            .opacity(settled ? 1 : 0)
            .offset(y: moving ? 10 : 0)
            .blur(radius: moving ? 2 : 0)
            .animation(settled ? .spring(duration: 0.4, bounce: 0).delay(0.04 + Double(index) * 0.055) : nil,
                       value: settled)
    }
}

private extension View {
    func settleIn(_ index: Int, _ settled: Bool) -> some View { modifier(SettleIn(index: index, settled: settled)) }
}

extension BriefingCard where Actions == EmptyView {
    init(lead: String = EarlVoice.inShort, text: String, query: String = "", onEdit: ((String) -> Void)? = nil) {
        self.init(lead: lead, text: text, query: query, onEdit: onEdit) { EmptyView() }
    }
}

/// A meeting that didn't finish: what happened, what's safe, one way forward.
/// Plain words, no jokes.
struct FailedCard: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting

    private var transcribed: Bool { !meeting.turns.isEmpty }

    private var safe: String? {
        switch (meeting.hasAudio, transcribed) {
        case (true, true): "Your recording and transcript are safe."
        case (true, false): "Your recording is safe."
        case (false, true): "Your transcript is safe."
        case (false, false): nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label(meeting.isUnreadable ? "I couldn't open this one."
                      : transcribed ? "I couldn't write the notes for this one." : "I couldn't transcribe this one.",
                      systemImage: "exclamationmark.triangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Paper.error)
                Text(meeting.info.error ?? "Something went wrong while processing.")
                    .font(.paperBody)
                    .foregroundStyle(Paper.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let safe {
                    Text(safe).font(.paperBody).foregroundStyle(Paper.ink)
                }
            }
            if meeting.isUnreadable {
                // D-4: a newer Earl wrote this. Only look at it or remove it; Earl never writes to it.
                HStack(spacing: 10) {
                    Button("Show in Finder") { state.reveal(meeting.id) }
                        .buttonStyle(.paperPrimary)
                    Button("Delete…", role: .destructive) { state.delete(meeting.id) }
                        .buttonStyle(.paperSecondary)
                }
            } else {
            HStack(spacing: 10) {
                Button("Try again") { state.retry(meeting.id) }
                    .buttonStyle(.paperPrimary)
                    .disabled(state.isBusy(meeting.id))
                if meeting.files.contains(where: { $0.name == "whisper.log" }) {
                    Button("Show log") { state.open(meeting.id, file: "whisper.log") }
                        .buttonStyle(.paperSecondary)
                }
            }
            }
            if !meeting.isUnreadable {
                StepTrail(steps: [
                    .init(title: meeting.info.duration > 0 ? "Recorded \(meeting.durationText)" : "Recorded",
                          phase: meeting.hasAudio || meeting.info.duration > 0 ? .done : .failed),
                    .init(title: "Transcript", phase: transcribed ? .done : .failed),
                    // Not reached when the transcript failed: neither done nor failed.
                    .init(title: "Notes", phase: transcribed ? .failed : .waiting),
                ])
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Paper.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Paper.hairline))
    }

}

// MARK: - Decided, open, to-dos

/// What it was about on the left (Round the table, Decided, Still open, …),
/// who does what on the right: Your to-dos, then Everyone else by person.
/// Every line is on the page; a long group shows its first lines and opens
/// the rest in place.
struct NotesColumns: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let notes: FrontPageNotes
    let query: String
    let wide: Bool
    var interactive = true
    var onPlay: ((Turn) -> Void)?

    /// Groups opened past their first lines.
    @State private var opened: Set<String> = []

    /// Lines a group shows before "› N more". One more than that shows whole:
    /// "› 1 more" would take a line to save one.
    static let cap = 5

    static func shownCount(_ count: Int, open: Bool) -> Int { open || count <= cap + 1 ? count : cap }

    static func split(_ todos: [ActionItem], userName: String?) -> (mine: [ActionItem], others: [ActionItem]) {
        let mine = todos.filter { ActionItems.isMine(owner: $0.owner, userName: userName) }
        let others = todos.filter { !ActionItems.isMine(owner: $0.owner, userName: userName) }
        return (mine, others)
    }

    /// Whether any group has more than it shows at first.
    static func overflows(_ notes: FrontPageNotes, userName: String?) -> Bool {
        let (mine, others) = split(notes.todos, userName: userName)
        return [notes.decisions.count, notes.open.count, notes.points.count, notes.answered.count, notes.rounds.count,
                mine.count, others.count].contains { shownCount($0, open: false) < $0 }
    }

    var body: some View {
        let words = PageWords(language: meeting.info.language)
        let (mine, others) = Self.split(notes.todos, userName: Prefs.userName)
        let kind = meeting.info.notesKind.flatMap(MeetingKind.init(rawValue:)) ?? .general // K-1
        let other = Array(notes.other.enumerated()).filter { !$0.element.bullets.isEmpty }
        let right = !notes.todos.isEmpty
        let leftColumn = VStack(alignment: .leading, spacing: 28) {
            if !notes.rounds.isEmpty { group(words.roundTable) { roundTable(notes.rounds) } }
            if !notes.points.isEmpty { group(words.points(kind)) { bullets("points", notes.points, marked: 1) } } // K-1
            if !notes.decisions.isEmpty { group(words.decided) { bullets("decided", notes.decisions, marked: 1) } }
            if !notes.open.isEmpty { group(words.stillOpen) { bullets("open", notes.open, marked: 0) } }
            if !notes.answered.isEmpty { group(words.answered) { bullets("answered", notes.answered, marked: 0) } } // K-1
            otherGroups(other)
        }
        let yoursGroup = group(kind.isListening ? words.forYou : words.yourTodos) {
            if mine.isEmpty {
                Text(words.nothingForYou)
                    .font(.paperBody)
                    .foregroundStyle(Paper.inkMuted)
            } else {
                yours(mine)
            }
        }
        // Wide, the columns keep their places even when one is empty: your
        // to-dos are always on the right, on every page.
        if wide && right {
            HStack(alignment: .top, spacing: Paper.Space.xl + 6) {
                leftColumn.frame(maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 28) {
                    yoursGroup
                    if !others.isEmpty {
                        group(words.everyoneElse, count: others.filter { !$0.done }.count) { everyoneElse(others, words: words) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else if !right {
            leftColumn
        } else {
            // One column: in the order you'd read the meeting back. What it
            // was about, what was decided, what's yours, then the rest.
            VStack(alignment: .leading, spacing: 28) {
                if !notes.rounds.isEmpty { group(words.roundTable) { roundTable(notes.rounds) } }
                if !notes.points.isEmpty { group(words.points(kind)) { bullets("points", notes.points, marked: 1) } }
                if !notes.decisions.isEmpty { group(words.decided) { bullets("decided", notes.decisions, marked: 1) } }
                yoursGroup
                if !notes.open.isEmpty { group(words.stillOpen) { bullets("open", notes.open, marked: 0) } }
                if !notes.answered.isEmpty { group(words.answered) { bullets("answered", notes.answered, marked: 0) } }
                if !others.isEmpty {
                    group(words.everyoneElse, count: others.filter { !$0.done }.count) { everyoneElse(others, words: words) }
                }
                otherGroups(other)
            }
        }
    }

    private func otherGroups(_ other: [EnumeratedSequence<[FrontPageNotes.Section]>.Element]) -> some View {
        ForEach(other, id: \.offset) { i, section in
            group(section.title) { bullets("other\(i)", section.bullets, marked: 0) }
        }
    }

    private func group(_ title: String, count: Int? = nil, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.paperTitle).foregroundStyle(Paper.ink)
                if let count, count > 0 {
                    Text("\(count)").font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
                }
            }
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func isOpen(_ key: String) -> Bool { opened.contains(key) }

    @ViewBuilder
    private func more(_ key: String, total: Int, shown: Int) -> some View {
        if total > Self.cap + 1 && interactive {
            let open = isOpen(key)
            MoreLine(text: open ? "Fewer" : "\(total - shown) more", open: open) {
                withAnimation(.spring(duration: 0.3, bounce: 0)) {
                    if open { opened.remove(key) } else { opened.insert(key) }
                }
            }
        }
    }

    /// `marked`: how many of the first bullets get the highlighter (at most two a page).
    @ViewBuilder
    private func bullets(_ key: String, _ items: [String], marked: Int) -> some View {
        // A search opens the group, so what it found is on the page.
        let found = items.dropFirst(Self.cap).contains { PageText.matches($0, query: query) }
        let shown = Array(items.prefix(Self.shownCount(items.count, open: isOpen(key) || found)))
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, text in
                EditableBullet(meetingID: meeting.id, raw: text, display: PageText.attributed(text, query: query), // E-1
                               marked: i < min(marked, 2), enabled: interactive)
            }
            if !found { more(key, total: items.count, shown: shown.count) }
        }
    }

    /// A stand-up's round the table: each person's face and name, their update under it.
    @ViewBuilder
    private func roundTable(_ lines: [String]) -> some View {
        let shown = Array(lines.prefix(Self.shownCount(lines.count, open: isOpen("rounds"))))
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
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
            more("rounds", total: lines.count, shown: shown.count)
        }
    }

    /// Your to-dos: one white list, a box per line. Ticking leaves the line where it is.
    @ViewBuilder
    private func yours(_ items: [ActionItem]) -> some View {
        let shown = Array(items.prefix(Self.shownCount(items.count, open: isOpen("mine"))))
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Rectangle().fill(Paper.hairline).frame(height: 1).padding(.leading, 42) }
                    TodoTicket(meeting: meeting, item: item, mine: true, query: query, interactive: interactive,
                               onPlay: onPlay, layout: .row)
                        .zIndex(Double(shown.count - i)) // the hover pill rides over the next line
                }
            }
            .background(Paper.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Paper.hairline))
            more("mine", total: items.count, shown: shown.count)
        }
    }

    /// Everyone else's to-dos under each person's face and name, in the order
    /// the notes name them; lines with no one's name last.
    @ViewBuilder
    private func everyoneElse(_ items: [ActionItem], words: PageWords) -> some View {
        let groups = PersonLine.groups(items)
        let limit = Self.shownCount(items.count, open: isOpen("others"))
        VStack(alignment: .leading, spacing: 16) {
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
            more("others", total: items.count, shown: min(limit, items.count))
        }
    }
}

/// "Nina: update" → ("Nina", "update"). Owners as the notes write them:
/// "**Nina**: ", "[Nina]: ".
enum PersonLine {
    static func split(_ line: String) -> (name: String?, text: String) {
        let s = ActionItems.splitOwner(line)
        return (s.owner, s.text)
    }

    /// "fix is in review" → "Fix is in review": an update reads as a sentence once its name is above it.
    static func sentence(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    struct Group: Equatable {
        var key: String
        var owner: String?
        var items: [ActionItem]
    }

    /// To-dos by owner, in the order owners first appear; no owner last.
    static func groups(_ items: [ActionItem]) -> [Group] {
        var out: [Group] = []
        var unowned: [ActionItem] = []
        for item in items {
            guard let owner = item.owner, !owner.isEmpty else { unowned.append(item); continue }
            let key = ActionItems.normalize(owner)
            if let i = out.firstIndex(where: { $0.key == key }) {
                out[i].items.append(item)
            } else {
                out.append(Group(key: key, owner: owner, items: [item]))
            }
        }
        if !unowned.isEmpty { out.append(Group(key: "", owner: nil, items: unowned)) }
        // Open lines first in each group, and people with nothing left to do last.
        for i in out.indices { out[i].items = out[i].items.filter { !$0.done } + out[i].items.filter(\.done) }
        let open = out.filter { $0.items.contains { !$0.done } }
        return open + out.filter { g in !g.items.contains { !$0.done } }
    }
}

/// A person's face and name, and what's theirs under it, indented to the name.
/// The face is their voice's when the notes' name matches one; otherwise
/// their initial on paper.
struct PersonBlock<Content: View>: View {
    let meeting: Meeting
    let owner: String?
    /// The label when there's no owner ("No one yet").
    var fallback: String?
    @ViewBuilder var content: Content

    static var indent: CGFloat { 32 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PersonLabel(meeting: meeting, owner: owner, fallback: fallback)
            content.padding(.leading, Self.indent)
        }
    }
}

struct PersonLabel: View {
    let meeting: Meeting
    let owner: String?
    var fallback: String?

    var body: some View {
        let mine = ActionItems.isMine(owner: owner, userName: Prefs.userName)
        let speaker = owner.flatMap { FrontPageMatch.speaker(for: $0, in: meeting.speakers) }
        HStack(spacing: 10) {
            Group {
                if mine {
                    SpeakerAvatar.badge(.me, size: 22)
                } else if let speaker {
                    SpeakerAvatar.badge(SpeakerFaces.look(for: speaker.sampleTurn, in: meeting.speakers), size: 22)
                } else {
                    InitialBadge(name: owner)
                }
            }
            .accessibilityHidden(true)
            Text(name(mine: mine, speaker: speaker))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(mine ? Paper.youText : owner == nil ? Paper.inkMuted : Paper.ink)
                .lineLimit(1)
        }
        .help(speaker?.name ?? owner ?? "")
    }

    private func name(mine: Bool, speaker: Speaker?) -> String {
        if mine { return "You" }
        guard let owner else { return fallback ?? "" }
        // The name as the conversation knows it; first names unless two people share one.
        if let full = speaker?.name, !full.isEmpty { return Self.short(full, in: meeting) }
        return owner.hasPrefix("Speaker ") ? owner : Self.short(owner, in: meeting)
    }

    static func short(_ name: String, in meeting: Meeting) -> String {
        let first = AttendeeName.firstName(name)
        let names = meeting.speakers.compactMap(\.name) + (meeting.info.attendees ?? []).map(\.name)
        let sharing = Set(names.filter { AttendeeName.firstName($0) == first && $0 != first })
        return sharing.count > 1 ? name : first
    }
}

/// Someone the notes name who isn't one of the voices: their initial in a
/// paper circle, the size of a face badge.
struct InitialBadge: View {
    let name: String?

    var body: some View {
        let initial = name.flatMap { $0.first(where: \.isLetter) }.map { String($0).uppercased() }
        ZStack {
            Circle().fill(Paper.paperSoft)
            Circle().strokeBorder(Paper.ticketDash, lineWidth: 1)
            if let initial {
                Text(initial).font(.system(size: 13, weight: .semibold)).foregroundStyle(Paper.inkMuted)
            } else {
                Image(systemName: "questionmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Paper.inkMuted)
            }
        }
        .frame(width: 22, height: 22)
    }
}

struct PageBullet: View {
    let text: AttributedString
    var marked = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text("•").font(.paperBody).foregroundStyle(Paper.inkMuted)
            Group {
                if marked {
                    Text(text).textRenderer(MarkerRenderer(color: Paper.marker))
                } else {
                    Text(text)
                }
            }
            .font(.paperBody)
            .lineSpacing(3)
            .foregroundStyle(Paper.ink)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A to-do. As a ticket (the To-dos page's look), as a row of your list, or
/// as a plain line under its owner. Yours have a box; on hover: "▶ 14:10 · Reminders".
struct TodoTicket: View {
    enum Layout { case ticket, row, plain }

    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let item: ActionItem
    let mine: Bool
    var query = ""
    var interactive = true
    var onPlay: ((Turn) -> Void)?
    var layout: Layout = .ticket

    @State private var hovering = false
    @State private var editing = false // E-1

    var body: some View {
        let source = onPlay == nil ? nil : PageMemo.source(for: item.text, in: meeting)
        framed {
            if mine {
                Button { state.toggleTodo(item) } label: {
                    // Level with the first line of text, whatever the layout.
                    TicketBox(checked: item.done).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
                }
                    .buttonStyle(.plain)
                    .disabled(!interactive)
                    .help(item.done ? "Mark as not done" : "Mark as done")
                    .accessibilityLabel(item.done ? "Mark as not done" : "Mark as done")
            } else if layout == .ticket, let owner = item.owner.flatMap({ FrontPageMatch.speaker(for: $0, in: meeting.speakers) }) {
                SpeakerAvatar.badge(SpeakerFaces.look(for: owner.sampleTurn, in: meeting.speakers), size: 20)
            }
            if editing { // E-1
                TodoEditor(meeting: meeting, item: item, mine: mine) { editing = false }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                label
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { if interactive && !state.isBusy(meeting.id) { editing = true } }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if hovering && interactive && !editing {
                TicketActions(reminders: state.reminders, meeting: meeting, item: item, mine: mine, source: source,
                              onPlay: onPlay, onEdit: { editing = true })
                    .offset(x: layout == .row ? -10 : 0, y: 12)
                    .transition(.opacity)
            }
        }
        .zIndex(hovering ? 1 : 0)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    @ViewBuilder
    private func framed(@ViewBuilder _ content: () -> some View) -> some View {
        switch layout {
        case .ticket:
            Ticket(mine: mine) { content() }
        case .row:
            HStack(alignment: .firstTextBaseline, spacing: 12) { content() }
                .font(.paperBody)
                .foregroundStyle(Paper.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        case .plain:
            // A bullet per line, like the notes beside it, so two to-dos never read as one.
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("•").font(.paperBody).foregroundStyle(Paper.inkMuted).accessibilityHidden(true)
                content()
            }
                .font(.paperBody)
                .foregroundStyle(Paper.ink)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
    }

    private var label: some View {
        var text = PageText.attributed(item.text, query: query)
        if !mine && layout == .ticket, let owner = item.owner {
            let speaker = FrontPageMatch.speaker(for: owner, in: meeting.speakers)
            var name = AttributedString(AttendeeName.firstName(speaker?.name ?? owner) + " · ")
            name.font = .system(size: 15, weight: .semibold)
            text = name + text
        }
        return Text(text)
            .lineSpacing(3)
            .strikethrough(item.done, color: Paper.inkMuted)
            .foregroundStyle(item.done ? Paper.inkMuted : Paper.ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The small pill a ticket shows on hover.
private struct TicketActions: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var reminders: RemindersSync
    let meeting: Meeting
    let item: ActionItem
    let mine: Bool
    let source: Turn?
    var onPlay: ((Turn) -> Void)?
    var onEdit: (() -> Void)? // E-1

    var body: some View {
        let sent = reminders.sent.contains(item.key)
        HStack(spacing: 8) {
            if let source, let onPlay {
                Button { onPlay(source) } label: {
                    Label(Meeting.timestamp(source.start), systemImage: "play.fill").labelStyle(TightLabel())
                }
                .help("Play from where it was said")
                dot
            }
            if !item.done {
                Button(sent ? "In Reminders" : "Reminders") {
                    Task { await reminders.send([item], meetings: state.meetings) }
                }
                .disabled(sent)
                .help(sent ? "Already in the Earl list in Reminders" : "Send to the Earl list in Reminders")
            }
            if !mine {
                if !item.done { dot }
                Button(item.done ? "Not done" : "Done") { state.toggleTodo(item) }
            }
            if let onEdit { // E-1
                if !item.done || !mine { dot } // else the play button's dot comes first, or nothing does
                Button(action: onEdit) { Image(systemName: "pencil").font(.system(size: 13, weight: .medium)) }
                    .help("Edit")
                    .accessibilityLabel("Edit")
            }
        }
        .buttonStyle(.plain)
        .font(.paperLabel)
        .foregroundStyle(Paper.ink)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(Paper.card, in: Capsule())
        .overlay(Capsule().strokeBorder(Paper.hairline))
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
    }

    private var dot: some View { Text("·").foregroundStyle(Paper.inkMuted) }
}

/// Icon and title close together.
struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 13, weight: .bold)).imageScale(.small).accessibilityHidden(true)
            configuration.title.monospacedDigit()
        }
    }
}

// MARK: - Kept between redraws

/// The page redraws whenever the app's state moves (a download, a level
/// meter, another meeting's progress). Reading the notes and finding where
/// each to-do was said are kept, so a long meeting stays quick.
@MainActor
enum PageMemo {
    private static var notesCache: [String: FrontPageNotes] = [:]
    private static var sourceCache: [String: Turn?] = [:]

    static func notes(_ markdown: String, meetingID: String) -> FrontPageNotes {
        let key = meetingID + "\u{1}" + markdown
        if let hit = notesCache[key] { return hit }
        if notesCache.count > 24 { notesCache.removeAll() }
        let notes = FrontPageNotes.parse(markdown, meetingID: meetingID)
        notesCache[key] = notes
        return notes
    }

    static func source(for task: String, in meeting: Meeting) -> Turn? {
        let turns = meeting.turns
        let key = "\(meeting.id)\u{1}\(turns.count)\u{1}\(turns.last?.end ?? 0)\u{1}\(task)"
        if let hit = sourceCache[key] { return hit }
        if sourceCache.count > 400 { sourceCache.removeAll() }
        let turn = FrontPageMatch.sourceTurn(for: task, in: turns)
        sourceCache[key] = turn
        return turn
    }
}

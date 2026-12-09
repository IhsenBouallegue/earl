import EarlCore
import EarlAudio
import EarlStages
import SwiftUI

// U-4: the recording screen. Top to bottom: a masthead with LIVE, the title and
// Stop; the stage of faces; a soft band where the turns build up as bubbles;
// a linen footer with Earl and the capture checks. Two loud things: the
// talking face and Stop.
// L-1: without captions the faces lead and bubbles hold dots. With captions
// the conversation leads: the faces become a slim strip under the masthead
// and the band takes the rest of the window, scrolling back through the turns.

struct RecordingView: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting

    var body: some View {
        VStack(spacing: 0) {
            masthead
            RecordingStageArea(stage: state.liveStage, meeting: meeting)
            RecordingFooter(meeting: meeting, elapsed: elapsed)
        }
        .paperBackground()
        // The masthead carries the title; keep the toolbar clear.
        .navigationTitle("")
    }

    private var elapsed: TimeInterval {
        state.recordingStartedAt.map { max(0, state.now.timeIntervalSince($0)) } ?? 0
    }

    /// The calendar's title while the meeting still has its default one.
    private var title: String {
        let info = meeting.info
        return info.titleIsDefault ? (info.calendarTitle ?? info.title) : info.title
    }

    private var masthead: some View {
        VStack(spacing: 0) {
            HStack(spacing: Paper.Space.md) {
                LivePill(elapsed: elapsed)
                Text(title)
                    .font(.paperHeadline(size: 26))
                    .foregroundStyle(Paper.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help([meeting.info.callLabel, meeting.info.attendeeLine].compactMap { $0 }.joined(separator: " · ")) // R1-2, R2-1
                Spacer(minLength: Paper.Space.md)
                InvitedButton(meeting: meeting)
                Button("Stop") { state.stopRecording() }
                    .buttonStyle(.paperStop)
                    .fixedSize()
                    .help("Stop and take notes")
            }
            .padding(.horizontal, 26)
            .padding(.top, 14)
            .padding(.bottom, 12)
            DoubleRule()
        }
    }

    static func tilde(_ url: URL) -> String {
        if let home = Sandbox.home { return url.path.replacingOccurrences(of: home.path, with: "~") } // U-0
        return url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

/// Faces and turns, split by whether this recording shows captions (L-1).
struct RecordingStageArea: View {
    @ObservedObject var stage: LiveStage
    let meeting: Meeting
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if stage.captions {
                SpeakerStage(stage: stage, meeting: meeting, compact: true)
                    .padding(.horizontal, Paper.Space.pageX)
                    .padding(.top, 18)
                    .padding(.bottom, 14)
                LiveChatBand(stage: stage)
                    .frame(maxHeight: .infinity)
            } else {
                SpeakerStage(stage: stage, meeting: meeting) // R2-5
                    .padding(.horizontal, Paper.Space.pageX)
                    .padding(.vertical, Paper.Space.md)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                LiveChatBand(stage: stage)
                    .frame(height: 290)
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0), value: stage.captions)
    }
}

// MARK: - Chat band

/// The turns so far as bubbles, newest at the bottom. Without captions the
/// last four show and older ones fade out at the top; with captions (L-1)
/// every turn the stage keeps is there to scroll back to, and the band stays
/// pinned to the newest while you don't. Redraws when `LiveStage` publishes
/// (about once a second while someone talks).
struct LiveChatBand: View {
    @ObservedObject var stage: LiveStage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Without captions: about what fits in the band; older turns are dropped, not scrolled.
    private static let visible = 4

    var body: some View {
        let turns = stage.captions ? stage.turns : Array(stage.turns.suffix(Self.visible))
        ZStack {
            if turns.isEmpty {
                Text(stage.captions ? "What people say appears here." : "Turns appear here as people talk.") // L-1
                    .font(.system(size: 14))
                    .foregroundStyle(Paper.inkMuted)
            } else if stage.captions {
                ScrollView {
                    rows(turns)
                        .padding(.top, 22)
                        .padding(.bottom, 18)
                        .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.automatic)
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .mask { topFade(0.05) }
            } else {
                rows(turns)
                    .padding(.top, 18)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .mask { topFade(0.07) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(Paper.paperSoft)
        .overlay(alignment: .top) { Rectangle().fill(Paper.hairline).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(stage.captions ? "What's been said" : "Turns so far")
    }

    /// L-2: one column of group-chat lines, text left-aligned, the column at
    /// most `column` wide in the middle of the band. New lines only fade in, so
    /// nothing slides while people talk.
    static let column: CGFloat = 860

    private func rows(_ turns: [LiveTurn]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(turns) { turn in
                LiveTurnRow(turn: turn, name: name(for: turn),
                            talking: stage.turnOpen && turn.id == stage.turns.last?.id,
                            full: stage.captions)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: Self.column, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Paper.Space.pageX)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: turns.map(\.id))
    }

    /// The oldest bubble fades out at the top instead of being cut.
    private func topFade(_ length: Double) -> some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: length)],
                       startPoint: .top, endPoint: .bottom)
    }

    private func name(for turn: LiveTurn) -> String {
        if turn.isMe { return StageFormat.you }
        return stage.faces.first { $0.voice == turn.voice }?.label ?? "Speaker \(turn.voice + 1)"
    }
}

/// L-2: one turn as a group-chat line: the face at the top left, the name in
/// the voice's colour with the time it started, then what was said in plain
/// ink. No bubble to grow and shrink; while the turn goes on, three dots sit in
/// a fixed slot beside the name.
struct LiveTurnRow: View {
    var turn: LiveTurn
    var name: String
    var talking: Bool
    /// With captions every word stays; without, a short tail.
    var full = true

    enum Content: Equatable {
        case dots(Int)
        case text(String)
    }

    /// Without captions, the tail of a turn that fits three lines of the band.
    static let maxCharacters = 210

    /// The live text (its last `maxCharacters` unless `full`, cut at a word
    /// with "…" in front); dots when there is no text.
    static func content(for turn: LiveTurn, full: Bool = false) -> Content {
        let text = turn.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return .dots(LiveTurn.dots(for: turn.seconds)) }
        guard !full, text.count > maxCharacters else { return .text(text) }
        var tail = text.suffix(maxCharacters)
        if let space = tail.firstIndex(of: " ") { tail = tail[tail.index(after: space)...] }
        return .text("…" + tail)
    }

    private var voice: VoiceColors { turn.isMe ? VoicePalette.you : VoicePalette.voice(turn.voice) }
    private var look: AvatarLook { turn.isMe ? .me : .voice(turn.voice) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SpeakerAvatar(look: look, pose: talking ? AvatarPose(mouth: 0.7) : .rest, size: 30, style: .badge)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(turn.isMe ? Paper.youText : voice.text)
                        .lineLimit(1)
                    Text(LivePill.clock(turn.start))
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(Paper.inkMuted)
                    TypingDots(color: Paper.inkMuted)
                        .opacity(talking ? 1 : 0)
                        .frame(width: 26, alignment: .leading)
                }
                switch Self.content(for: turn, full: full) {
                case .text(let text):
                    Text(text)
                        .font(.system(size: 16))
                        .foregroundStyle(Paper.ink)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                case .dots(let count):
                    HStack(spacing: 7) {
                        ForEach(0..<count, id: \.self) { _ in
                            Circle().fill(voice.face).frame(width: 6, height: 6)
                        }
                    }
                    .frame(height: 20)
                    .animation(.easeOut(duration: 0.2), value: count)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(turn.text.isEmpty
            ? (talking ? StageFormat.talking(LiveFace(voice: turn.voice, label: name, seconds: turn.seconds, isActive: true))
                       : "\(name), \(StageFormat.talk(turn.seconds))")
            : "\(name): \(turn.text)")
    }
}

/// L-2: who the invite lists, one click away instead of chips under the
/// faces: the calendar says who was invited, not which voice is whose.
struct InvitedButton: View {
    let meeting: Meeting
    @State private var open = false

    var body: some View {
        let names = (meeting.info.attendees ?? []).filter { !$0.isMe }.map(\.name)
        if !names.isEmpty {
            Button { open.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "person.2").font(.system(size: 12, weight: .semibold))
                    Text("\(names.count) invited")
                }
                .font(.paperLabel)
                .foregroundStyle(Paper.inkMuted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Who the invite lists")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                        Text(name).font(.system(size: 14)).foregroundStyle(Paper.ink)
                    }
                }
                .padding(16)
                .frame(minWidth: 200, alignment: .leading)
            }
        }
    }
}

// MARK: - Footer

/// Earl, a short line, and the capture checks, on linen.
struct RecordingFooter: View {
    let meeting: Meeting
    var elapsed: TimeInterval

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var penTilt = false

    var body: some View {
        let line = EarlVoice.whileRecording(elapsed: elapsed)
        HStack(spacing: 12) {
            EarlAvatar(size: 28)
            Image(systemName: "pencil")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Paper.inkMuted)
                .rotationEffect(.degrees(penTilt ? 10 : -10), anchor: .bottomLeading)
                .accessibilityHidden(true)
            EarlLine(lead: line.lead, text: line.text, inline: true, leadSize: 18, textFont: .system(size: 14))
                .lineLimit(1)
                .id(line.lead)
                .transition(.opacity)
                .help("Audio is saved to \(RecordingView.tilde(meeting.folder.deletingLastPathComponent())).")
            Spacer(minLength: 16)
            HStack(spacing: 18) {
                LiveMeters()
                if meeting.info.usedSpeakers == true { // R2-4
                    Label("Echo cleanup", systemImage: "checkmark")
                        .font(.system(size: 14))
                        .foregroundStyle(Paper.inkMuted)
                        .help(EchoHint.text(usedSpeakers: true))
                }
            }
            .fixedSize()
        }
        .animation(.easeInOut(duration: 0.6), value: line.lead)
        .padding(.horizontal, 26)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Paper.sidebar)
        .overlay(alignment: .top) { Rectangle().fill(Paper.hairline).frame(height: 1) }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { penTilt = true }
        }
    }
}

extension EarlVoice {
    /// U-4: what Earl says in the recording footer. The line changes every few
    /// minutes, so it stays alive without ever asking to be read.
    static let recordingLines: [(lead: String, text: String)] = [
        (listening, "The words appear after the call."),
        ("Noted.", "Notes follow when you stop."),
        ("Still here.", "Nothing leaves this Mac."),
        ("All ears.", "Who talks shows above; what they said comes after."),
    ]

    static func whileRecording(elapsed: TimeInterval) -> (lead: String, text: String) {
        recordingLines[Int(max(0, elapsed) / 240) % recordingLines.count]
    }
}

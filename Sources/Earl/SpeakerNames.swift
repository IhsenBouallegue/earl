import EarlCore
import EarlAudio
import EarlStages
import EarlWhisper
import EarlFluid
import EarlLLM
import SwiftUI

// R2-3: names for the voices R2-2 found. You name them by clicking a chip or a
// badge; before that, the local LLM makes a first guess from how people
// address each other ("Tom, can you…").

extension Prefs.Key {
    static let guessSpeakerNames = "guessSpeakerNames"
}

extension Prefs {
    static var guessSpeakerNames: Bool {
        Prefs.defaults.object(forKey: Key.guessSpeakerNames) as? Bool ?? true
    }
}

extension Speaker {
    /// The name on a badge or chip: a guess gets a "?", and its evidence as the tooltip.
    static func badge(for turn: Turn, in speakers: [Speaker]) -> (name: String, help: String?) {
        let name = displayName(for: turn, in: speakers)
        guard let speaker = speakers.first(where: { $0.id == turn.speakerID }) else { return (name, nil) }
        if speaker.isRecognised { return (name, speaker.recognisedHelp) } // R3-3
        guard speaker.isGuess else { return (name, nil) }
        return (name + "?", "Guessed: " + (speaker.evidence ?? "from the conversation"))
    }
}

extension SpeakerNameGuesser {
    init() { self.init(summarizer: Self.namesSummarizer()) }

    /// The notes model, or the one chosen for name guessing (R2-7).
    static func namesSummarizer() -> Summarizer {
        var s = Summarizer()
        s.model = Prefs.nameModel
        s.reasoning = Prefs.notesThinking(s.model) // size the load as the notes will
        return s
    }
}

// MARK: - App state

extension AppState {
    func renameSpeaker(meetingID: String, speakerID: String, name: String) {
        editSpeakers(meetingID) { _, speakers in
            // A name is one person: a voice that only had it as a guess (or
            // by voice) gives it up. A confirmed one keeps it; that's a merge
            // the user can do on purpose.
            for other in speakers where other.id != speakerID && other.nameSource != .confirmed
                && other.name?.lowercased() == name.lowercased() {
                speakers = SpeakerEdit.rename(speakers, id: other.id, to: nil, source: nil)
            }
            speakers = SpeakerEdit.rename(speakers, id: speakerID, to: name, source: .confirmed)
        }
    }

    func confirmSpeaker(meetingID: String, speakerID: String) {
        editSpeakers(meetingID) { _, speakers in
            guard let name = speakers.first(where: { $0.id == speakerID })?.name else { return }
            speakers = SpeakerEdit.rename(speakers, id: speakerID, to: name, source: .confirmed)
        }
    }

    func clearSpeakerName(meetingID: String, speakerID: String) {
        editSpeakers(meetingID) { _, speakers in
            speakers = SpeakerEdit.rename(speakers, id: speakerID, to: nil, source: nil)
        }
    }

    func mergeSpeakers(meetingID: String, from: String, into: String) {
        editSpeakers(meetingID, mergedInto: [from: into]) { turns, speakers in // E-1
            (turns, speakers) = SpeakerEdit.merge(turns: turns, speakers: speakers, from: from, into: into)
        }
    }

    /// Names you've confirmed in recent meetings, newest first, for suggestions.
    func recentSpeakerNames(limit: Int = 12) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for m in meetings {
            for s in m.speakers where s.nameSource == .confirmed {
                guard let name = s.name, seen.insert(name.lowercased()).inserted else { continue }
                out.append(name)
                if out.count == limit { return out }
            }
        }
        return out
    }

    /// Applies a change to a meeting's turns and speakers and saves them.
    /// E-1: the notes are patched to the new names in place (NotesPatch),
    /// instead of being flagged as out of date.
    private func editSpeakers(_ id: String, mergedInto: [String: String] = [:],
                              _ change: (inout [Turn], inout [Speaker]) -> Void) {
        guard !isBusy(id), var meeting = store.load(Prefs.storageURL.appendingPathComponent(id)) else { return }
        let before = (turns: meeting.turns, speakers: meeting.speakers)
        change(&meeting.turns, &meeting.speakers)
        guard meeting.turns != before.turns || meeting.speakers != before.speakers else { return }
        do {
            meeting = try NotesPatch.saveSpeakerEdit(meeting, before: before, mergedInto: mergedInto, store: store) // E-1
            // R3-3: names you set teach the voice library, if you opted in.
            VoiceStore.shared.learn(meetingID: id, before: before.speakers, after: meeting.speakers,
                                    attendees: meeting.info.attendees ?? [])
            // W-1: a confirmed name spreads to the same voice in other meetings.
            let confirmed = VoicePropagation.newlyConfirmed(before: before.speakers, after: meeting.speakers)
            if !confirmed.isEmpty { propagateVoices(meetingID: id, names: confirmed) }
        } catch {
            NSLog("Earl: couldn't save speaker names: \(error)")
        }
        store.saveMarkdown(meeting)
        reload()
        reminders.loadSent(meetings: meetings) // E-1: renamed to-dos keep their reminders
    }

    /// Runs the guesser during processing. Failures are logged, never fatal.
    func guessSpeakerNames(_ meeting: Meeting) async -> [Speaker] {
        let attendees = meeting.info.attendees ?? []
        let log = LogFile(meeting.folder.appendingPathComponent("whisper.log"))
        guard !SpeakerNameGuesser.candidates(in: meeting).isEmpty else {
            log.write("Addressed: none")
            log.write("Name guesses: none")
            log.write("Guessed names: none")
            return meeting.speakers
        }
        // Q-3: names from direct address first (no LLM), then the model for
        // whatever's left.
        let guesser = SpeakerNameGuesser()
        let result = await SpeakerNameGuesser.combinedGuess(meeting: meeting, attendees: attendees,
                                                             userName: Prefs.userName, guesser: guesser)
        log.write("Addressed: " + SpeakerNameGuesser.addressedLogLine(result.addressed))
        if let error = result.modelError {
            log.write("Guessing speaker names failed: \(error)")
        }
        // Q-2: log the model's raw guesses and why each was dropped, so
        // "Guessed names: none" doesn't hide whether the model found
        // nothing or the checks dropped everything it found.
        log.write("Name guesses: " + SpeakerNameGuesser.logLine(result.modelOutcomes))
        // V-1: one name per person across voice, address and the model.
        let (guesses, dropped) = result.final(speakers: meeting.speakers)
        log.write("Guessed names: " + NameCollisions.logLine(kept: guesses, dropped: dropped))
        return SpeakerNameGuesser.apply(guesses, to: meeting.speakers)
    }
}

// MARK: - Views

struct SpeakerNamePopover: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting
    let speakerID: String
    var dismiss: () -> Void
    @State private var name = ""
    @FocusState private var focused: Bool
    /// R3-3: the one-time question after the first name you confirm.
    @State private var askingConsent = false

    private var speaker: Speaker? { meeting.speakers.first { $0.id == speakerID } }

    /// Attendees nobody has yet, then names from recent meetings, filtered by what's typed.
    private var suggestions: [String] {
        let used = Set(meeting.speakers.compactMap { $0.name?.lowercased() })
        let attendees = (meeting.info.attendees ?? []).filter { !$0.isMe }.map(\.name)
        var seen = used, out: [String] = []
        for n in attendees + state.recentSpeakerNames() where seen.insert(n.lowercased()).inserted {
            out.append(n)
        }
        let typed = name.trimmingCharacters(in: .whitespaces)
        let filtered = typed.isEmpty ? out : out.filter {
            $0.localizedCaseInsensitiveContains(typed) && $0.lowercased() != typed.lowercased()
        }
        return Array(filtered.prefix(6))
    }

    private var mergeTargets: [Speaker] {
        guard let speaker else { return [] }
        return meeting.speakers.filter { $0.id != speakerID && $0.track == speaker.track }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if askingConsent {
                VoiceConsentPrompt(meetingID: meeting.id, done: dismiss) // R3-3
            } else if let speaker {
                Text("Who is \(Speaker.displayName(for: speaker.sampleTurn, in: meeting.speakers))?")
                    .font(.paperTitle)
                    .foregroundStyle(Paper.ink)
                if speaker.isGuess {
                    Text("Earl's guess" + (speaker.evidence.map { ": \($0)" } ?? "."))
                        .font(.system(size: 13))
                        .foregroundStyle(Paper.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if speaker.isRecognised, let help = speaker.recognisedHelp { // R3-3
                    Label(help, systemImage: "waveform")
                        .font(.system(size: 13))
                        .foregroundStyle(Paper.inkMuted)
                }
                HStack {
                    TextField("Name", text: $name, prompt: Text("Name"))
                        .textFieldStyle(.roundedBorder)
                        .focused($focused)
                        .onSubmit(save)
                    Button("Save", action: save)
                        .buttonStyle(.paperPrimary)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == speaker.name
                                  || state.isBusy(meeting.id))
                }
                if !suggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(suggestions, id: \.self) { suggestion in
                            Button {
                                name = suggestion
                                save()
                            } label: {
                                Text(suggestion).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(HoverRowStyle())
                        }
                    }
                }
                Divider()
                HStack {
                    if speaker.isGuess || speaker.isRecognised { // R3-3: voice matches confirm the same way
                        Button("Confirm") {
                            state.confirmSpeaker(meetingID: meeting.id, speakerID: speakerID)
                            finish()
                        }
                    }
                    if !mergeTargets.isEmpty {
                        Menu("Merge with…") {
                            ForEach(mergeTargets) { target in
                                Button(Speaker.displayName(for: target.sampleTurn, in: meeting.speakers)) {
                                    state.mergeSpeakers(meetingID: meeting.id, from: speakerID, into: target.id)
                                    dismiss()
                                }
                            }
                        }
                        .fixedSize()
                        .help("For when one person was split in two")
                    }
                    Spacer()
                    if speaker.name != nil {
                        Button("Clear Name") {
                            state.clearSpeakerName(meetingID: meeting.id, speakerID: speakerID)
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(state.isBusy(meeting.id))
            } else {
                Text("This speaker is gone. Probably merged.").foregroundStyle(Paper.inkMuted)
            }
        }
        .padding(16)
        .frame(width: 320)
        .onAppear {
            name = speaker?.name ?? ""
            focused = true
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        state.renameSpeaker(meetingID: meeting.id, speakerID: speakerID, name: trimmed)
        finish()
    }

    /// R3-3: after the first name you confirm, asks once about remembering voices.
    private func finish() {
        if VoiceConsentPrompt.shouldAsk { askingConsent = true } else { dismiss() }
    }
}

/// Above the briefing after names changed: the notes still use the old ones.
/// E-1: renames now patch the notes in place, so the front page no longer
/// shows this on its own; "Summarize again" stays in the More menu.
struct NamesChangedNotice: View {
    @EnvironmentObject private var state: AppState
    let meeting: Meeting

    var body: some View {
        HStack(spacing: 12) {
            Text("Names changed since the notes were written.")
                .font(.system(size: 14))
                .foregroundStyle(Paper.inkMuted)
            Spacer(minLength: 8)
            Button("Update the notes") { state.resummarize(meeting.id) }
                .buttonStyle(.paperSecondary)
                .disabled(state.isBusy(meeting.id))
        }
    }
}

/// The R2-3 line in the Speakers card.
struct GuessNamesToggle: View {
    @AppStorage(Prefs.Key.guessSpeakerNames, store: Prefs.defaults) private var guess = true

    var body: some View {
        Toggle("Guess names from the conversation", isOn: $guess)
            .help("After transcribing, the local AI suggests names from how people address each other.")
    }
}

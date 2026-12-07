import EarlCore
import EarlAudio
import EarlLLM
import SwiftUI

// R3-3: remembers the voices of people you've named, so Earl can name them
// again in later meetings. Voice prints are biometric data, so this is opt-in,
// stays in one file on this Mac, and every voice can be deleted.

extension Prefs.Key {
    static let rememberVoices = "rememberVoices"
    /// Whether the naming popover has asked once for consent.
    static let voicesConsentAsked = "voicesConsentAsked"
}

extension Prefs {
    static var rememberVoices: Bool {
        // P-1: "Keep only the text" turns voice memory off, whatever was chosen here.
        get { (Prefs.defaults.object(forKey: Key.rememberVoices) as? Bool ?? false) && !textOnly }
        set { Prefs.defaults.set(newValue, forKey: Key.rememberVoices) }
    }
    static var voicesConsentAsked: Bool {
        get { Prefs.defaults.object(forKey: Key.voicesConsentAsked) as? Bool ?? false }
        set { Prefs.defaults.set(newValue, forKey: Key.voicesConsentAsked) }
    }
    static let voicesURL = supportDir.appendingPathComponent("voices.json")
}

// MARK: - Storage

/// The voice library on disk, shared by processing, the popover and Settings.
@MainActor
final class VoiceStore: ObservableObject {
    static let shared = VoiceStore(url: Prefs.voicesURL)

    let url: URL
    /// The setting, replaceable in tests so they never touch your real voices.
    let isEnabled: () -> Bool
    @Published private(set) var library: VoiceLibrary

    init(url: URL, isEnabled: @escaping () -> Bool = { Prefs.rememberVoices }) {
        self.url = url
        self.isEnabled = isEnabled
        library = VoiceLibrary(voices: Self.read(url))
    }

    var voices: [Voice] { library.voices }

    nonisolated static func read(_ url: URL) -> [Voice] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? decode(data)) ?? []
    }

    /// D-4: the one place voices.json is decoded (the app and the compatibility tests).
    nonisolated static func decode(_ data: Data) throws -> [Voice] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([Voice].self, from: data)
    }

    /// Writes the file readable by you only, or removes it when no voices are left.
    nonisolated static func write(_ voices: [Voice], to url: URL) throws {
        let fm = FileManager.default
        guard !voices.isEmpty else {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            return
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(voices)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Created 0600 from the start, then moved into place, so the prints are never readable by others.
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".voices-\(UUID().uuidString).json")
        guard fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(tmp.path, url.path) == 0 else {
            try? fm.removeItem(at: tmp)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func change(_ body: (inout VoiceLibrary) -> Void) {
        var lib = library
        body(&lib)
        guard lib != library else { return }
        library = lib
        do {
            try Self.write(lib.voices, to: url)
        } catch {
            NSLog("Earl: couldn't save voices: \(error)")
        }
    }

    /// After you named speakers in a meeting. Does nothing unless you opted in.
    func learn(meetingID: String, before: [Speaker], after: [Speaker], attendees: [Attendee]) {
        guard isEnabled() else { return }
        change { $0.update(meetingID: meetingID, before: before, after: after, attendees: attendees) }
    }

    /// Names the unnamed call voices that sound like someone you've named
    /// before. Returns the speakers and a line for the log.
    func recognise(_ speakers: [Speaker], attendees: [Attendee]) -> (speakers: [Speaker], log: String?) {
        guard isEnabled(), !library.voices.isEmpty else { return (speakers, nil) }
        let matches = library.matches(for: speakers, attendees: attendees)
        guard !matches.isEmpty else { return (speakers, "Recognised by voice: none") }
        let named = library.apply(matches, to: speakers)
        let ids = Set(matches.map(\.voiceID))
        change { lib in
            for i in lib.voices.indices where ids.contains(lib.voices[i].id) { lib.voices[i].updatedAt = Date() }
        }
        let line = matches.map { m in
            "\(m.speakerID) = \(named.first { $0.id == m.speakerID }?.name ?? "?") (\(String(format: "%.2f", m.score)))"
        }.joined(separator: ", ")
        return (named, "Recognised by voice: " + line)
    }

    func delete(_ id: UUID) {
        change { $0.voices.removeAll { $0.id == id } }
    }

    func forgetAll() {
        library = VoiceLibrary()
        try? FileManager.default.removeItem(at: url)
    }
}

// MARK: - Speakers named by voice

extension Speaker {
    var isRecognised: Bool { nameSource == .voice && !(name ?? "").isEmpty }

    /// "Recognised by voice (Sarah, 3 meetings)".
    var recognisedHelp: String? {
        guard isRecognised, let name else { return nil }
        return "Recognised by voice (\(name)\(evidence.map { ", \($0)" } ?? ""))"
    }

    static func recognisedByVoice(_ turn: Turn, in speakers: [Speaker]) -> Bool {
        speakers.first { $0.id == turn.speakerID }?.isRecognised ?? false
    }
}

extension AppState {
    /// After consent: learns every name already confirmed in this meeting.
    func learnVoices(meetingID: String) {
        guard let meeting = store.load(Prefs.storageURL.appendingPathComponent(meetingID)) else { return }
        VoiceStore.shared.learn(meetingID: meetingID, before: [], after: meeting.speakers,
                                attendees: meeting.info.attendees ?? [])
    }
}

// MARK: - Views

/// The small waveform next to a name Earl recognised by voice.
struct RecognisedMark: View {
    var body: some View {
        Image(systemName: "waveform")
            .font(.paperLabel)
            .foregroundStyle(Paper.inkMuted)
            .accessibilityLabel("Recognised by voice")
    }
}

/// Asked once in the naming popover, after the first name you confirm.
struct VoiceConsentPrompt: View {
    @EnvironmentObject private var state: AppState
    let meetingID: String
    var done: () -> Void

    static var shouldAsk: Bool { !Prefs.voicesConsentAsked && !Prefs.rememberVoices && !Prefs.textOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Remember voices?", systemImage: "waveform").font(.paperTitle)
            Text("Remember voices so Earl can recognise people next time? Voice fingerprints stay on this Mac.")
                .font(.settingsRow)
                .fixedSize(horizontal: false, vertical: true)
            Text("You can see and delete them in Settings, under Speakers.")
                .font(.settingsNote)
                .foregroundStyle(Paper.inkMuted)
            HStack {
                Spacer()
                Button("Not now") {
                    Prefs.voicesConsentAsked = true
                    done()
                }
                .buttonStyle(.paperSecondary)
                Button("Remember voices") {
                    Prefs.voicesConsentAsked = true
                    Prefs.rememberVoices = true
                    state.learnVoices(meetingID: meetingID)
                    done()
                }
                .buttonStyle(.paperPrimary)
            }
        }
    }
}

/// The R3-3 part of the Speakers card: the switch and the voices kept.
struct VoiceSettings: View {
    @AppStorage(Prefs.Key.rememberVoices, store: Prefs.defaults) private var remember = false
    @AppStorage(Prefs.Key.textOnly, store: Prefs.defaults) private var textOnly = false // P-1
    @ObservedObject private var store = VoiceStore.shared
    @State private var offerForget = false
    @State private var confirmForgetAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Remember voices across meetings", isOn: textOnly ? .constant(false) : $remember)
                .disabled(textOnly)
                .help(textOnly ? "Off while “Keep only the text” is on, under Privacy."
                               : "Voices you name are recognised in later meetings. Voice fingerprints stay on this Mac.")
                .onChange(of: remember) { _, on in
                    Prefs.voicesConsentAsked = true
                    if !on, !store.voices.isEmpty { offerForget = true }
                }
            if (remember && !textOnly) || !store.voices.isEmpty {
                if store.voices.isEmpty {
                    Text("No voices yet. Name someone in a meeting and Earl will know them next time.")
                        .font(.settingsNote)
                        .foregroundStyle(Paper.inkMuted)
                } else {
                    VStack(spacing: 0) {
                        ForEach(store.voices.sorted { $0.updatedAt > $1.updatedAt }) { voice in
                            row(voice)
                        }
                    }
                    HStack {
                        Text("Voice fingerprints stay on this Mac.")
                            .font(.settingsNote)
                            .foregroundStyle(Paper.inkMuted)
                        Spacer()
                        Button("Forget all voices") { confirmForgetAll = true }
                            .buttonStyle(.paperSecondary)
                            .controlSize(.small)
                    }
                }
            }
        }
        .alert("Forget the stored voices too?", isPresented: $offerForget) {
            Button("Forget voices", role: .destructive) { store.forgetAll() }
            Button("Keep them", role: .cancel) {}
        } message: {
            Text("Earl won't use them while this is off. Kept, \(count) stay on this Mac until you forget them.")
        }
        .alert("Forget all voices?", isPresented: $confirmForgetAll) {
            Button("Forget all", role: .destructive) { store.forgetAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(count) will be deleted from this Mac. Names already in your meetings stay.")
        }
    }

    private var count: String {
        store.voices.count == 1 ? "1 voice" : "\(store.voices.count) voices"
    }

    private func row(_ voice: Voice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").foregroundStyle(Paper.inkMuted)
            VStack(alignment: .leading, spacing: 2) {
                Text(voice.name).font(.settingsRowTitle)
                Text(Self.detail(voice)).font(.settingsNote).foregroundStyle(Paper.inkMuted)
            }
            Spacer()
            Button {
                store.delete(voice.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Paper.inkMuted)
            .help("Forget \(voice.name)'s voice")
        }
        .padding(.vertical, 6)
    }

    /// "3 samples · 2 meetings · last heard yesterday".
    static func detail(_ voice: Voice, now: Date = Date()) -> String {
        let samples = voice.samples.count == 1 ? "1 sample" : "\(voice.samples.count) samples"
        let meetings = voice.meetings == 1 ? "1 meeting" : "\(voice.meetings) meetings"
        let heard = voice.updatedAt.formatted(.relative(presentation: .named, unitsStyle: .wide))
        return "\(samples) · \(meetings) · last heard \(heard)"
    }
}

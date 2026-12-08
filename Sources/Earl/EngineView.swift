import EarlCore
import EarlAudio
import EarlStages
import EarlFluid
import EarlLLM
import ServiceManagement
import SwiftUI

/// Settings, "Under the hood": every capability as a tile on a Control
/// Center-style board, grouped by when it happens, with Earl's plan beside
/// it (SettingsBoard.swift). A tile opens its panel under its row.
struct EngineView: View {
    @EnvironmentObject private var state: AppState

    /// The main window draws the masthead itself, edge to edge, like every page.
    var showsMasthead = true

    var body: some View {
        SettingsPage(showsMasthead: showsMasthead, calendar: state.calendar,
                     detector: state.callDetector, shortcut: state.shortcut)
    }
}

private struct SettingsPage: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var engine: Engine

    let showsMasthead: Bool
    @ObservedObject var calendar: CalendarService
    @ObservedObject var detector: CallDetector
    @ObservedObject var shortcut: GlobalShortcut

    @AppStorage(Prefs.Key.storagePath, store: Prefs.defaults) private var storagePath = Prefs.defaultStoragePath
    @AppStorage(Prefs.Key.keepAudio, store: Prefs.defaults) private var keepAudio = true
    @AppStorage(Prefs.Key.textOnly, store: Prefs.defaults) private var textOnly = false // P-1
    @AppStorage(Prefs.Key.whisperModel, store: Prefs.defaults) private var whisperModel = Prefs.defaultWhisperModel
    @AppStorage(Prefs.Key.transcriptionEngine, store: Prefs.defaults) private var transcriptionEngine = TranscriptionEngine.whisper.rawValue
    @ObservedObject private var downloads = ModelDownloads.shared
    private var parakeet: ModelSlot { downloads.slot(FluidModel.parakeet) }
    @AppStorage(Prefs.Key.language, store: Prefs.defaults) private var language = Prefs.defaultLanguage
    @AppStorage(Prefs.Key.summariesEnabled, store: Prefs.defaults) private var summariesEnabled = true
    @AppStorage(Prefs.Key.llmURL, store: Prefs.defaults) private var llmURL = Prefs.defaultLLMURL
    @AppStorage(Prefs.Key.llmModel, store: Prefs.defaults) private var llmModel = Prefs.defaultLLMModel
    @AppStorage(Prefs.Key.callStartAction, store: Prefs.defaults) private var startAction = CallDetectionMachine.StartAction.ask
    @AppStorage(Prefs.Key.callEndAction, store: Prefs.defaults) private var endAction = CallDetectionMachine.EndAction.ask
    @AppStorage(Prefs.Key.callAppsOff, store: Prefs.defaults) private var appsOff = ""
    @AppStorage(Prefs.Key.calendarEnabled, store: Prefs.defaults) private var calendarEnabled = true
    @AppStorage(Prefs.Key.calendarsOff, store: Prefs.defaults) private var calendarsOff = ""
    @AppStorage(Prefs.Key.briefNudge, store: Prefs.defaults) private var briefNudge = true
    @AppStorage(Prefs.Key.recordShortcut, store: Prefs.defaults) private var storedShortcut = KeyCombo.defaultRecord.json
    @AppStorage(Prefs.Key.liveTranscript, store: Prefs.defaults) private var captions = false
    @AppStorage(Prefs.Key.separateSpeakers, store: Prefs.defaults) private var separate = true
    @AppStorage(Prefs.Key.guessSpeakerNames, store: Prefs.defaults) private var guessNames = true
    @AppStorage(Prefs.Key.rememberVoices, store: Prefs.defaults) private var rememberVoices = false
    @AppStorage(Prefs.Key.vocabulary, store: Prefs.defaults) private var vocabulary = ""
    @AppStorage(Prefs.Key.notesLanguage, store: Prefs.defaults) private var notesLanguage = NotesLanguage.automatic
    @AppStorage(Prefs.Key.userName, store: Prefs.defaults) private var userName = ""

    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var checkAutomatically = Updates.shared.automaticallyChecks
    @State private var showOtherServer = false
    @State private var copiedDiagnostics = false

    @State private var open: SettingsCapability? = DemoMode.settingsOpen
    /// The tile or plan step under the pointer.
    @State private var pointing: SettingsCapability?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let captionModel = NemotronStream.Model(modelsDir: Prefs.modelsDir)

    var body: some View {
        VStack(spacing: 0) {
            if showsMasthead { Masthead("Settings") }
            GeometryReader { geo in
                // The plan sits beside the board when the board keeps four columns next to it.
                let wide = geo.size.width >= 900
                let plan = min(320, max(280, geo.size.width * 0.28))
                HStack(spacing: 0) {
                    ScrollViewReader { scroller in
                        ScrollView {
                            board(compactPlan: !wide)
                                .padding(.horizontal, Paper.Space.pageX)
                                .padding(.top, PageGrid.top)
                                .padding(.bottom, PageGrid.bottom)
                                .frame(maxWidth: 1100, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .onChange(of: open) { _, cap in
                            guard let cap else { return }
                            // Once the panel has opened, scroll only as far as needed to show it.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                withAnimation(SettingsMotion.open) { scroller.scrollTo("panel-\(cap.id)") }
                            }
                        }
                        .onAppear {
                            if let open {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { scroller.scrollTo("panel-\(open.id)") }
                            }
                        }
                    }
                    if wide {
                        ScrollView {
                            planView(compact: false).padding(24)
                        }
                        .scrollIndicators(.never)
                        .background(Paper.card)
                        // A floating panel, like the conversation beside a meeting.
                        .clipShape(RoundedRectangle(cornerRadius: Paper.Radius.panel, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Paper.Radius.panel, style: .continuous).strokeBorder(Paper.hairline))
                        .shadow(color: .black.opacity(0.14), radius: 20, x: 0, y: 10)
                        .padding(.top, 10)
                        .padding(.trailing, 12)
                        .padding(.bottom, 12)
                        .frame(width: plan)
                    }
                }
            }
        }
        .paperBackground(.paper)
        .font(.settingsRow)
        .foregroundStyle(Paper.ink)
        .task {
            // Keep the page live while it's visible (server state, downloads, storage).
            while !Task.isCancelled {
                await state.refreshEngine()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .onAppear {
            for slot in [parakeet, downloads.slot(FluidModel.liveSpeakers), downloads.slot(captionModel),
                         downloads.slot(FluidModel.speakers)] { slot.refresh() }
        }
    }

    private func toggleOpen(_ capability: SettingsCapability) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : SettingsMotion.open) {
            open = open == capability ? nil : capability
        }
    }

    // MARK: - The board

    private func board(compactPlan: Bool) -> some View {
        let states = capabilityStates
        return VStack(alignment: .leading, spacing: 0) {
            Text("Under the hood")
                .font(.paperHeadline)
                .foregroundStyle(Paper.ink)
            Text("Click a tile to change it.")
                .font(PageGrid.sublineFont)
                .foregroundStyle(Paper.inkMuted)
                .padding(.top, PageGrid.subline)
            if compactPlan {
                planView(compact: true)
                    .paperCard(padding: 18, radius: Paper.Radius.panel)
                    .padding(.top, Paper.Space.lg)
            }
            ForEach(SettingsPhase.allCases) { phase in
                VStack(alignment: .leading, spacing: 12) {
                    Text(phase.title)
                        .font(.paperTitle(size: 20))
                        .foregroundStyle(Paper.ink)
                    TileGrid {
                        ForEach(SettingsCapability.inPhase(phase)) { cap in
                            CapabilityTile(capability: cap, state: states[cap]!, open: open == cap,
                                           highlighted: pointing == cap, action: { toggleOpen(cap) },
                                           footnote: footnote(cap)) {
                                extra(cap)
                            }
                            .anchorPreference(key: OpenOutlineKey.self, value: .bounds) {
                                open == cap ? .init(tile: $0) : .init()
                            }
                            .onHover { inside in
                                if inside { pointing = cap } else if pointing == cap { pointing = nil }
                            }
                            .layoutValue(key: TileRoleKey.self, value: .tile(cap.size, open: open == cap))
                        }
                        if let open, open.phase == phase {
                            panel(open)
                                .anchorPreference(key: OpenOutlineKey.self, value: .bounds) { .init(panel: $0) }
                                .id("panel-\(open.id)")
                                .layoutValue(key: TileRoleKey.self, value: .panel)
                                .transition(reduceMotion ? .opacity
                                    : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)),
                                                  removal: .opacity.animation(.easeOut(duration: 0.12))))
                        }
                    }
                    .openOutline()
                }
                .padding(.top, 30)
            }
        }
    }

    private func planView(compact: Bool) -> some View {
        EarlPlan(lines: planLines, focus: open ?? pointing, compact: compact,
                 pick: { cap in if open != cap { toggleOpen(cap) } },
                 hover: { cap in pointing = cap })
    }

    // MARK: - Tile extras: one-click choices and glances

    /// What fills a wide or large tile: the card's purpose, in one small list.
    @ViewBuilder
    private func extra(_ cap: SettingsCapability) -> some View {
        switch cap {
        case .calls:
            // What happens when a call starts.
            TileList {
                TileListRow.choice("Ask me", selected: startAction == .ask) { startAction = .ask }
                TileListRow.choice("Record", selected: startAction == .record) { startAction = .record }
                TileListRow.choice("Nothing", selected: startAction == .nothing, last: true) { startAction = .nothing }
            }
        case .speakers:
            TileList {
                TileListRow.check("Guess names", isOn: $guessNames)
                TileListRow.check("Remember", isOn: textOnly ? .constant(false) : $rememberVoices, last: true)
            }
            .disabled(!separate)
            .opacity(separate ? 1 : 0.5)
        case .vocabulary:
            VocabularyQuickAdd(vocabulary: $vocabulary)
        case .storage:
            UsageBar(audio: engine.audioBytes, total: engine.storageBytes)
        case .transcript:
            // Who writes it down, and in what language.
            let list = installedTranscribers.prefix(3)
            TileList {
                ForEach(Array(list.enumerated()), id: \.element.id) { _, t in
                    TileListRow.choice(t.name, selected: t.selected, t.choose)
                }
                TileListRow(title: "Language", last: true) {
                    if usesParakeet {
                        Text("Any").font(.system(size: 13.5)).foregroundStyle(Paper.inkMuted)
                    } else {
                        RowMenu(selection: $language, options: languageOptions)
                    }
                }
            }
        case .notes:
            // Who writes them, and in what language.
            TileList {
                if !engine.notesBackend.isBuiltIn {
                    ForEach(engine.server.models.prefix(3)) { m in
                        TileListRow.choice(m.id.split(separator: "/").last.map(String.init) ?? m.id,
                                           selected: engine.notesModel == m.id) { llmModel = m.id }
                    }
                }
                TileListRow(title: "Language", last: true) {
                    RowMenu(selection: $notesLanguage, options: NotesLanguage.options.map {
                        ($0.code, $0.code == NotesLanguage.automatic ? "As spoken" : $0.name)
                    })
                }
            }
            .disabled(!summariesEnabled)
            .opacity(summariesEnabled ? 1 : 0.5)
        default:
            EmptyView()
        }
    }

    private func footnote(_ cap: SettingsCapability) -> String? {
        switch cap {
        case .transcript: transcriptFootnote
        case .notes: notesFootnote
        default: nil
        }
    }

    private var transcriptFootnote: String {
        if usesParakeet { return "Neural Engine · \(parakeet.installedBytes.map(Format.bytes) ?? ParakeetEngine.approxSize)" }
        let option = WhisperModelOption.all.first { $0.path == whisperModel }
        return "GPU · " + (option.map { Format.bytes(engine.installedModels[$0.file] ?? $0.bytes) } ?? "")
    }

    private var notesFootnote: String {
        switch engine.notesBackend {
        case .none: "No writer yet"
        case .builtIn: engine.server.reachable ? "Built in · running" : "Built in · starts when needed"
        case .lmStudio: engine.server.reachable ? "LM Studio · running" : "LM Studio · starts when needed"
        case .ollama: engine.server.reachable ? "Ollama · running" : "Ollama · off"
        case .custom(let url): URL(string: url)?.host ?? url
        }
    }

    private struct Transcriber { let id: String; let name: String; let selected: Bool; let choose: () -> Void }

    /// The transcribers on this Mac, for one-click switching on the tile.
    private var installedTranscribers: [Transcriber] {
        var list: [Transcriber] = []
        if parakeet.installedBytes != nil {
            list.append(Transcriber(id: "parakeet", name: ParakeetEngine.modelName, selected: usesParakeet) {
                transcriptionEngine = TranscriptionEngine.parakeetUltra.rawValue
            })
        }
        for option in WhisperModelOption.all where engine.installedModels[option.file] != nil {
            list.append(Transcriber(id: option.file, name: option.name,
                                    selected: !usesParakeet && whisperModel == option.path) {
                whisperModel = option.path
                transcriptionEngine = TranscriptionEngine.whisper.rawValue
            })
        }
        return list
    }

    private var languageOptions: [(String, String)] {
        Prefs.languages.map { ($0.code, $0.code == Prefs.defaultLanguage ? "Any" : $0.name) }
    }

    // MARK: - Panels

    @ViewBuilder
    private func panel(_ cap: SettingsCapability) -> some View {
        let close = { toggleOpen(cap) }
        switch cap {
        case .vocabulary, .general, .storage:
            CapabilityPanel(capability: cap, close: close, hasPreview: false) { EmptyView() } controls: { options(cap) }
        default:
            CapabilityPanel(capability: cap, close: close) { preview(cap) } controls: { options(cap) }
        }
    }

    @ViewBuilder
    private func preview(_ cap: SettingsCapability) -> some View {
        switch cap {
        case .calls: CallOfferPreview(action: startAction, shortcut: KeyCombo.fromSetting(storedShortcut)?.display)
        case .calendar: CalendarPreview(on: calendarEnabled && calendar.isAllowed)
        case .briefs: BriefPreview(on: briefNudge)
        case .shortcut: KeycapsPreview(keys: KeyCombo.fromSetting(storedShortcut)?.display ?? "")
        case .recording: TracksPreview()
        case .whosTalking: FacesPreview(on: separate)
        case .captions: CaptionPreview(on: captions && downloads.slot(captionModel).installedBytes != nil)
        case .transcript: TranscriptPreview()
        case .speakers: NamesPreview(on: separate, guessing: guessNames)
        case .notes: NotesPreview(on: summariesEnabled)
        case .privacy: KeptPreview(textOnly: textOnly, keepAudio: keepAudio, voices: rememberVoices && !textOnly)
        case .storage: UsageBar(audio: engine.audioBytes, total: engine.storageBytes, large: true)
        case .vocabulary, .general: EmptyView()
        }
    }

    @ViewBuilder
    private func options(_ cap: SettingsCapability) -> some View {
        switch cap {
        case .calls: CallDetectionSettings()
        case .calendar: CalendarSettings()
        case .briefs:
            Text("10 minutes before a meeting you've had before.")
                .font(.system(size: 15))
                .foregroundStyle(Paper.inkMuted)
        case .shortcut: ShortcutSettings()
        case .recording: recordingOptions
        case .whosTalking: WhileRecordingSettings(part: .speakers)
        case .captions: WhileRecordingSettings(part: .captions)
        case .transcript: transcriptOptions
        case .vocabulary: VocabularySettings()
        case .speakers: SpeakerSettings()
        case .notes: notesOptions
        case .privacy: PrivacySettings()
        case .storage: storageOptions
        case .general: generalOptions
        }
    }

    // MARK: - What each tile says

    private var capabilityStates: [SettingsCapability: CapabilityState] {
        Dictionary(uniqueKeysWithValues: SettingsCapability.allCases.map { ($0, capabilityState($0)) })
    }

    private func capabilityState(_ cap: SettingsCapability) -> CapabilityState {
        func downloading(_ p: Double?) -> String { p.map { "Downloading \(Int($0 * 100))%" } ?? "Downloading" }
        func get(_ size: String, _ go: @escaping () -> Void) -> TileAction {
            TileAction(title: size, symbol: "arrow.down.circle.fill", help: "Download to this Mac (\(size))", perform: go)
        }

        switch cap {
        case .calls:
            let apps = CallApps.all.filter { !CallApps.parseOff(appsOff).contains($0.id) }.count
            return .init(status: startAction == .nothing ? .off : .on, value: apps == 1 ? "1 app watched" : "\(apps) apps watched")

        case .calendar:
            // Turning it on asks for access the first time, or opens System Settings after a no.
            let toggle = Binding(get: { calendarEnabled && calendar.isAllowed }, set: { on in
                calendarEnabled = on
                guard on, !calendar.isAllowed else { calendar.refreshUpcoming(); return }
                if calendar.status == .notDetermined {
                    Task { if await calendar.requestAccess() { calendarEnabled = true } }
                } else {
                    openCalendarPrivacy()
                }
            })
            if calendarEnabled && !calendar.isAllowed && calendar.status != .notDetermined {
                return .init(status: .needs("No access"), value: "", toggle: toggle, toggleEnabled: false,
                             next: TileAction(title: "Allow", symbol: "lock.open", perform: openCalendarPrivacy))
            }
            let used = calendar.calendars.filter { !CallApps.parseOff(calendarsOff).contains($0.id) }.count
            let on = calendarEnabled && calendar.isAllowed
            return .init(status: on ? .on : .off, value: on ? (used == 1 ? "1 calendar" : "\(used) calendars") : "Off",
                         toggle: toggle)

        case .briefs:
            return .init(status: briefNudge ? .on : .off, value: briefNudge ? "10 min before" : "Off",
                         toggle: Binding(get: { briefNudge }, set: { briefNudge = $0; BriefNudger.shared.evaluate() }))

        case .shortcut:
            if shortcut.registrationError != nil { return .init(status: .needs("Taken by another app"), value: "") }
            let combo = KeyCombo.fromSetting(storedShortcut)
            return .init(status: combo == nil ? .off : .on, value: combo?.display ?? "None")

        case .recording:
            if engine.microphone != .granted {
                return .init(status: .needs("Mic not allowed"), value: "",
                             next: TileAction(title: "Allow", symbol: "lock.open") { state.openPrivacySettings("Privacy_Microphone") })
            }
            if engine.screenAudio != .granted {
                return .init(status: .needs("Call not allowed"), value: "",
                             next: TileAction(title: "Allow", symbol: "lock.open") { state.openPrivacySettings("Privacy_ScreenCapture") })
            }
            return .init(status: .on, value: "Mic + call")

        case .whosTalking:
            let slot = downloads.slot(FluidModel.liveSpeakers)
            if let p = slot.progress { return .init(status: .working(p), value: downloading(p)) }
            if slot.installedBytes == nil {
                return .init(status: .off, value: "\(LiveSpeakerModel.approxSize) to get", next: get(LiveSpeakerModel.approxSize) { slot.download() })
            }
            return .init(status: separate ? .on : .off, value: separate ? "On" : "Off with Speakers")

        case .captions:
            let slot = downloads.slot(captionModel)
            let fetch = { downloads.download(captionModel) { error in if error == nil, captionModel.isInstalled { captions = true } } }
            let toggle = Binding(get: { captions && slot.installedBytes != nil }, set: { captions = $0 })
            if let p = slot.progress {
                return .init(status: .working(p), value: downloading(p), toggle: toggle, toggleEnabled: false)
            }
            if slot.installedBytes == nil {
                return .init(status: .off, value: "\(NemotronStream.Model.approxSize) to get", toggle: toggle, toggleEnabled: false,
                             next: get(NemotronStream.Model.approxSize, fetch))
            }
            return .init(status: captions ? .on : .off, value: captions ? "On" : "Off", toggle: toggle)

        case .transcript:
            if let p = parakeet.progress ?? WhisperModelOption.all.lazy.compactMap({ engine.downloads[$0.file] }).first {
                return .init(status: .working(p), value: downloading(p))
            }
            guard whisperOK else {
                // The quickest way to a working transcript from here.
                if !usesParakeet, engine.whisperInstalled, let option = WhisperModelOption.all.first(where: { $0.path == whisperModel }) {
                    return .init(status: .needs("Model missing"), value: "", next: get(Format.bytes(option.bytes)) { engine.download(option) })
                }
                return .init(status: .needs("No transcriber"), value: "", next: get(ParakeetEngine.approxSize) {
                    transcriptionEngine = TranscriptionEngine.parakeetUltra.rawValue
                    parakeet.download()
                })
            }
            return .init(status: .on, value: transcriberName)

        case .vocabulary:
            let n = VocabularyPrompt.terms(from: vocabulary).count
            if n > 0 && usesParakeet { return .init(status: .off, value: "Unused with Parakeet") }
            return .init(status: n == 0 ? .off : .on, value: n == 0 ? "None yet" : n == 1 ? "1 word" : "\(n) words")

        case .speakers:
            let slot = downloads.slot(FluidModel.speakers)
            if let p = slot.progress {
                return .init(status: .working(p), value: downloading(p), toggle: $separate, toggleEnabled: false)
            }
            if separate && slot.installedBytes == nil {
                return .init(status: .off, value: "Not downloaded", toggle: $separate, toggleEnabled: false,
                             next: get(Diarizer.approxSize) { slot.download() })
            }
            return .init(status: separate ? .on : .off, value: separate ? "Told apart" : "Off", toggle: $separate)

        case .notes:
            let backend = engine.notesBackend
            if let p = builtInModels.lazy.compactMap({ engine.downloads[$0.file] }).first {
                return .init(status: .working(p), value: downloading(p), toggle: $summariesEnabled, toggleEnabled: false)
            }
            if !summariesEnabled { return .init(status: .off, value: "Off", toggle: $summariesEnabled) }
            if backend == .none, let model = builtInModels.first {
                return .init(status: .needs("No writer"), value: "", toggle: $summariesEnabled, toggleEnabled: false,
                             next: get(model.approxSize) { engine.download(model) })
            }
            if case .custom = backend, !engine.server.reachable {
                return .init(status: .needs("Server unreachable"), value: "", toggle: $summariesEnabled)
            }
            return .init(status: .on, value: shortModel, toggle: $summariesEnabled)

        case .privacy:
            return .init(status: .on, value: textOnly ? "Text only" : keepAudio ? "Keeps audio" : "Deletes audio")

        case .storage:
            return .init(status: .on, value: "\(engine.meetingCount == 1 ? "1 meeting" : "\(engine.meetingCount) meetings")")

        case .general:
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
            return .init(status: .on, value: version.map { "Earl \($0)" } ?? "Development build")
        }
    }

    private func openCalendarPrivacy() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    private var transcriberName: String {
        usesParakeet ? ParakeetEngine.modelName
            : WhisperModelOption.all.first { $0.path == whisperModel }?.name ?? "Whisper"
    }

    // MARK: - Earl's plan

    /// What Earl will do, step by step, in a few words each. What he does,
    /// never the tools: those are on the tiles.
    private var planLines: [PlanLine] {
        var lines: [PlanLine] = []
        func step(_ cap: SettingsCapability, _ text: String, on: Bool = true, needs: Bool = false, symbol: String? = nil) {
            lines.append(PlanLine(capability: cap, text: text, on: on, needsYou: needs, symbol: symbol))
        }

        switch startAction {
        case .ask: step(.calls, "Ask to record calls")
        case .record: step(.calls, "Record calls by myself")
        case .nothing: step(.calls, "Wait for you to record", on: false)
        }
        if startAction != .nothing {
            switch endAction {
            case .ask: step(.calls, "Ask before stopping", symbol: "stop.fill")
            case .stop: step(.calls, "Stop when it ends", symbol: "stop.fill")
            case .nothing: step(.calls, "Record until you stop", symbol: "stop.fill")
            }
        }
        if !calendarEnabled { step(.calendar, "No calendar", on: false) }
        else if !calendar.isAllowed { step(.calendar, "Calendar needs access", needs: true) }
        else { step(.calendar, "Name meetings from calendar") }
        step(.briefs, briefNudge ? "Brief you beforehand" : "No briefs", on: briefNudge)

        if recordingOK { step(.recording, "Record you and the call") }
        else { step(.recording, "Can't hear the call yet", needs: true) }
        let faces = separate && downloads.slot(FluidModel.liveSpeakers).installedBytes != nil
        step(.whosTalking, faces ? "Show who's talking" : "No live faces", on: faces)
        let live = captions && downloads.slot(captionModel).installedBytes != nil
        step(.captions, live ? "Caption as you talk" : "No live captions", on: live)
        if let combo = KeyCombo.fromSetting(storedShortcut) { step(.shortcut, "\(combo.display) to record") }

        if !whisperOK { step(.transcript, "Can't transcribe yet", needs: true) }
        else { step(.transcript, "Write down every word") }
        if separate {
            step(.speakers, guessNames ? "Tell voices apart, guess names" : "Tell voices apart")
            if rememberVoices && !textOnly { step(.speakers, "Recognise known voices", symbol: "waveform.badge.checkmark") }
        } else {
            step(.speakers, "One voice for the call", on: false)
        }
        if !summariesEnabled { step(.notes, "No notes", on: false) }
        else if engine.notesBackend == .none { step(.notes, "Notes need a writer", needs: true) }
        else { step(.notes, "Write decisions and to-dos") }

        if textOnly { step(.privacy, "Keep only the text") }
        else if keepAudio { step(.privacy, "Keep the audio", symbol: "waveform") }
        else { step(.privacy, "Delete audio afterwards") }
        step(.storage, "Save to \(storagePath)", symbol: "folder.fill")
        return lines
    }

    // MARK: - Shared reads

    private var recordingOK: Bool { engine.microphone == .granted && engine.screenAudio == .granted }
    private var usesParakeet: Bool { transcriptionEngine == TranscriptionEngine.parakeetUltra.rawValue }
    private var whisperOK: Bool {
        usesParakeet ? parakeet.installedBytes != nil
            : engine.whisperInstalled && FileManager.default.fileExists(atPath: whisperModel)
    }
    private var shortModel: String {
        if case .builtIn(let m) = engine.notesBackend { return m.displayName } // D-3: "Qwen3.5 9B", not its id
        let model = engine.notesModel
        return model.split(separator: "/").last.map(String.init) ?? model
    }

    private func setOpenAtLogin(_ on: Bool) {
        openAtLogin = on
        try? on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
    }

    // MARK: - Recording

    private var recordingOptions: some View {
        VStack(alignment: .leading, spacing: 18) {
            PermissionLine(title: "Microphone", detail: "Your voice.",
                           allowed: engine.microphone == .granted) { state.openPrivacySettings("Privacy_Microphone") }
            PermissionLine(title: "Screen & System Audio", detail: "The call. No video.",
                           allowed: engine.screenAudio == .granted) { state.openPrivacySettings("Privacy_ScreenCapture") }
            OptionRow(label: "Microphone in use") {
                Text(engine.microphoneName ?? "None").font(.system(size: 15))
                Button("Change…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
                }
                .buttonStyle(.paperSecondary)
            }
        }
    }

    // MARK: - Transcript

    private var transcriptOptions: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !engine.whisperInstalled && !usesParakeet {
                StatusLabel(kind: .attention, text: "The transcriber is missing. Install Earl again.")
            }
            ModelTiles {
                parakeetTile
                ForEach(WhisperModelOption.all) { whisperTile($0) }
            }
            if let error = parakeet.error ?? engine.whisperDownloadFailure {
                StatusLabel(kind: .attention, text: error)
            }
            if usesParakeet {
                OptionRow(label: "Language") {
                    Text("Found by itself, sentence by sentence.").font(.system(size: 15))
                }
            } else {
                OptionRow(label: "Language") {
                    MenuPick(label: "Language", selection: $language, options: languageOptions)
                }
            }
        }
    }

    private var parakeetTile: some View {
        ModelTile(name: ParakeetEngine.modelName, note: "Neural Engine. Twice as fast, cool and quiet. No vocabulary.",
                  size: parakeet.installedBytes.map(Format.bytes) ?? ParakeetEngine.approxSize,
                  installed: parakeet.installedBytes != nil, selected: usesParakeet, progress: parakeet.progress,
                  choose: { transcriptionEngine = TranscriptionEngine.parakeetUltra.rawValue },
                  download: { parakeet.download() }, cancel: { parakeet.cancel() },
                  delete: { parakeet.delete() })
    }

    private func whisperTile(_ option: WhisperModelOption) -> some View {
        let installed = engine.installedModels[option.file]
        return ModelTile(name: option.name, note: option.note,
                         size: Format.bytes(installed ?? option.bytes),
                         installed: installed != nil,
                         selected: !usesParakeet && whisperModel == option.path,
                         progress: engine.downloads[option.file],
                         choose: {
                             whisperModel = option.path
                             transcriptionEngine = TranscriptionEngine.whisper.rawValue
                         },
                         download: { engine.download(option) }, cancel: { engine.cancelDownload(option) },
                         delete: { engine.deleteModel(option) })
    }

    // MARK: - Notes

    private var notesOptions: some View {
        // D-3: Earl picks the note writer by what's on this Mac.
        let backend = engine.notesBackend
        return VStack(alignment: .leading, spacing: 20) {
            OptionRow(label: "Writer") { serverStatus(backend) }

            if backend == .none || backend.isBuiltIn {
                ModelTiles {
                    ForEach(builtInModels, id: \.id) { model in
                        let installed = engine.builtInInstalled[model.file]
                        ModelTile(name: model.displayName, note: "Built in. Runs on this Mac.",
                                  size: installed.map(Format.bytes) ?? model.approxSize,
                                  installed: installed != nil, selected: backend == .builtIn(model: model),
                                  progress: engine.downloads[model.file],
                                  download: { engine.download(model) },
                                  cancel: { engine.cancelDownload(model) },
                                  delete: { Task { await engine.deleteModel(model) } })
                    }
                }
                if let error = builtInModels.lazy.compactMap(engine.downloadFailure).first {
                    StatusLabel(kind: .attention, text: error)
                }
            }

            if backend != .none && !engine.server.models.isEmpty {
                OptionGroup(title: "Model", note: "Bigger: slower, more accurate.") {
                    NotesModelList(models: engine.server.models, active: engine.notesModel) // R2-7
                }
                NotesOptions(models: engine.server.models, active: engine.notesModel) // R2-7
            }

            if backend != .none { testArea }

            DisclosureGroup(isExpanded: $showOtherServer) {
                VStack(alignment: .leading, spacing: 12) {
                    OptionRow(label: "Server address") {
                        TextField("Server address", text: $llmURL).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    }
                    OptionRow(label: "Model ID") {
                        TextField("Model ID", text: $llmModel).textFieldStyle(.roundedBorder).frame(maxWidth: 320)
                    }
                    Text("Any OpenAI-compatible server. Leave \(Prefs.defaultLLMURL) for LM Studio or Ollama on this Mac.")
                        .font(.system(size: 13))
                        .foregroundStyle(Paper.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .controlSize(.large)
                .padding(.top, 10)
            } label: {
                Text("Use another server").font(.system(size: 15, weight: .medium))
            }
            .task(id: llmURL) {
                // Typing a URL: look again once the typing pauses.
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                await state.refreshEngine()
            }
            .onChange(of: llmModel) { Task { await state.refreshEngine() } } // the pick shows at once
        }
    }

    /// This Mac's tier first, then any other built-in note writer on disk (so it can go).
    private var builtInModels: [BuiltInModel] {
        let mine = BuiltInModel.forMemory(ProcessInfo.processInfo.physicalMemory)
        return [mine] + BuiltInModel.known.filter { $0 != mine && engine.builtInInstalled[$0.file] != nil }
    }

    /// Which program writes the notes, whether it runs, and what can be done, side by side.
    @ViewBuilder
    private func serverStatus(_ backend: NotesBackend) -> some View {
        switch backend {
        case .none:
            StatusLabel(kind: .attention, text: "None yet. Download one below.")
        case .builtIn:
            StatusLabel(kind: engine.server.reachable ? .ok : .idle,
                        text: engine.server.reachable ? "Built in, running" : "Built in, starts when needed")
        case .custom(let url):
            StatusLabel(kind: engine.server.reachable ? .ok : .attention,
                        text: engine.server.reachable ? "Your server, running" : "Can't reach \(url)")
        case .ollama:
            StatusLabel(kind: engine.server.reachable ? .ok : .idle,
                        text: engine.server.reachable ? "Ollama, running" : "Ollama, off")
        case .lmStudio:
            StatusLabel(kind: engine.server.reachable ? .ok : .idle,
                        text: engine.server.reachable ? "LM Studio, running" : "LM Studio, starts when needed")
            if !engine.server.reachable && Summarizer.hasLMStudio {
                Button(engine.startingServer ? "Starting…" : "Start Now") {
                    Task { await engine.startServer() }
                }
                .buttonStyle(.paperSecondary)
                .disabled(engine.startingServer)
            }
            Button("Open LM Studio") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/LM Studio.app"))
            }
            .buttonStyle(.paperSecondary)
        }
    }

    private var testArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            OptionRow(label: "Try it") {
                Button {
                    Task { await engine.runTest() }
                } label: {
                    Label(engine.testRunning ? "Writing…" : "Write a test note", systemImage: "play.fill")
                }
                .buttonStyle(.paperSecondary)
                .disabled(engine.testRunning)
                if let speed = engine.testSpeed {
                    Text("\(Int(speed)) tokens/s")
                        .font(.system(size: 15).monospacedDigit())
                        .foregroundStyle(Paper.inkMuted)
                }
            }
            if let error = engine.testError {
                StatusLabel(kind: .attention, text: error)
            } else if !engine.testOutput.isEmpty {
                Text(engine.testOutput)
                    .font(.system(size: 15))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Paper.paperSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    // MARK: - Storage

    private var storageOptions: some View {
        VStack(alignment: .leading, spacing: 18) {
            UsageBar(audio: engine.audioBytes, total: engine.storageBytes, large: true)
            OptionRow(label: "Meetings") {
                Text(storagePath).font(.system(size: 15)).textSelection(.enabled)
                Button("Show") { NSWorkspace.shared.open(Prefs.storageURL) }.buttonStyle(.paperSecondary)
                Button("Move…", action: chooseFolder).buttonStyle(.paperSecondary)
            }
            OptionRow(label: "Models") {
                Text(RecordingView.tilde(Prefs.modelsDir)).font(.system(size: 15)).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 200, alignment: .leading)
                    .help(RecordingView.tilde(Prefs.modelsDir))
                Button("Show") { NSWorkspace.shared.open(Prefs.modelsDir) }.buttonStyle(.paperSecondary)
            }
            if engine.audioBytes > 0 {
                OptionRow(label: "Old audio", note: "Transcripts and notes stay.") {
                    Button("Delete \(Format.bytes(engine.audioBytes)) of Audio…") { state.deleteAllAudio() }
                        .buttonStyle(.paperSecondary)
                }
            }
        }
    }

    // MARK: - General

    private var generalOptions: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String
        return VStack(alignment: .leading, spacing: 18) {
            SwitchRow(label: "Open at login", isOn: Binding(get: { openAtLogin }, set: { setOpenAtLogin($0) }))
            OptionRow(label: "Version") {
                Text(version.map { "Earl \($0)" } ?? "Development build").font(.system(size: 15))
                if Updates.shared.isRunning {
                    Button("Check for Updates") { Updates.shared.checkNow() }.buttonStyle(.paperSecondary)
                }
            }
            if Updates.shared.isRunning {
                SwitchRow(label: "Check every day", isOn: $checkAutomatically)
                    .onChange(of: checkAutomatically) { _, on in Updates.shared.automaticallyChecks = on }
            }
            OptionRow(label: "Diagnostics") {
                Button(copiedDiagnostics ? "Copied" : "Copy Diagnostics") { copyDiagnostics() }
                    .buttonStyle(.paperSecondary)
            }
        }
    }

    private func copyDiagnostics() {
        let text = Diagnostics.report(Diagnostics.snapshot(engine: engine, meetings: state.meetings))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedDiagnostics = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copiedDiagnostics = false
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Prefs.storageURL
        if panel.runModal() == .OK, let url = panel.url {
            storagePath = (url.path as NSString).abbreviatingWithTildeInPath
            state.reload()
        }
    }
}

/// A permission: a big mark, its name and what it's for, and the way to allow
/// it right beside it.
struct PermissionLine: View {
    let title: String
    let detail: String
    let allowed: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: allowed ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(allowed ? Paper.ok : Paper.error)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(allowed ? detail : "Not allowed. " + detail)
                    .font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
            }
            if !allowed {
                Button("Allow…", action: open).buttonStyle(.paperPrimary)
            }
        }
    }
}

/// How the room is used: audio against everything else.
struct UsageBar: View {
    let audio: Int64
    let total: Int64
    var large = false

    var body: some View {
        let share = total > 0 ? min(1, Double(audio) / Double(total)) : 0
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Capsule().fill(Paper.ink).frame(width: max(4, geo.size.width * share))
                    Capsule().fill(Paper.hairline)
                }
            }
            .frame(height: large ? 14 : 10)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { legends }
                VStack(alignment: .leading, spacing: 4) { legends }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var legends: some View {
        legend(Paper.ink, "Audio", Format.bytes(audio))
        legend(Paper.hairline, "Text", Format.bytes(max(0, total - audio)))
    }

    private func legend(_ color: Color, _ name: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(name) \(value)").font(.system(size: 13).monospacedDigit()).foregroundStyle(Paper.inkMuted)
                .fixedSize()
        }
    }
}

// MARK: - U-3: settings type and rules

extension Font {
    /// A settings row: labels, toggles, values.
    static let settingsRow = Font.system(size: 16)
    /// The name of a model or permission in a row.
    static let settingsRowTitle = Font.system(size: 16, weight: .semibold)
    /// Explanations under a control, sizes, paths. The 13 pt floor.
    static let settingsNote = Font.system(size: 14)
}

/// A tan hairline between the parts of a settings card (instead of the grey
/// system divider).
struct SettingsRule: View {
    /// Inside a settings card, space does the separating.
    @Environment(\.settingsDetail) private var inDetail

    var body: some View {
        if inDetail {
            Color.clear.frame(height: 6)
        } else {
            Rectangle().fill(Paper.hairline).frame(height: 1)
        }
    }
}

/// A row's value as a quiet menu: the current choice and a chevron.
struct RowMenu<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        Menu {
            ForEach(options.indices, id: \.self) { i in
                Button { selection = options[i].0 } label: {
                    if options[i].0 == selection { Label(options[i].1, systemImage: "checkmark") } else { Text(options[i].1) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(options.first { $0.0 == selection }?.1 ?? "")
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 13.5))
            .foregroundStyle(Paper.ink)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .pointerStyle(.link)
    }
}

/// Vocabulary on its tile: the words so far, and a field to add one.
struct VocabularyQuickAdd: View {
    @Binding var vocabulary: String
    @State private var draft = ""

    var body: some View {
        let terms = VocabularyPrompt.terms(from: vocabulary)
        VStack(alignment: .leading, spacing: 6) {
            if !terms.isEmpty {
                WrapLayout(spacing: 4, lineSpacing: 4) {
                    ForEach(Array(terms.suffix(4)), id: \.self) { term in
                        Text(term).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Paper.paperSoft, in: Capsule())
                    }
                    if terms.count > 4 { Text("+\(terms.count - 4)").font(.system(size: 12.5)).foregroundStyle(Paper.inkMuted) }
                }
                .frame(maxHeight: 44, alignment: .topLeading)
                .clipped()
            }
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: 12, weight: .bold)).foregroundStyle(Paper.inkMuted)
                TextField("Add a word", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .onSubmit(add)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Paper.paperSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    private func add() {
        let word = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        vocabulary = vocabulary.isEmpty ? word : vocabulary.trimmingCharacters(in: .newlines) + "\n" + word
        draft = ""
    }
}

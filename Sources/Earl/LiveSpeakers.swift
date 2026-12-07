import EarlCore
import EarlAudio
import EarlStages
import EarlWhisper
import EarlFluid
import EarlLLM
import CoreML
import FluidAudio
import Foundation
import SwiftUI

// R2-5: live speaker tracking for the recording screen's stage, with
// FluidAudio's streaming Sortformer (option A of the spec). On the T-1
// meetings it put the right face on the talking voice 68–92 % of the time,
// against 26–53 % for rolling WeSpeaker prints (option B), whose 1.5 s
// prints of different voices were nearly as alike as prints of the same one.
// Sortformer tracks at most four voices; a fifth shares a face. The offline
// R2-2 diarization stays the source of truth for the transcript.

// MARK: - Model

extension Prefs {
    /// FluidAudio keeps the streaming model in a folder of its own under this one.
    static let liveSpeakerModelsDir = modelsDir.appendingPathComponent("live-speakers", isDirectory: true)
}

/// The live model in Earl's models folder.
extension LiveSpeakerModel {
    static var repoDir: URL { repoDir(in: Prefs.liveSpeakerModelsDir) }
    static var modelURL: URL { modelURL(in: Prefs.liveSpeakerModelsDir) }
    static var isInstalled: Bool { isInstalled(in: Prefs.liveSpeakerModelsDir) }

    static var installedBytes: Int64 {
        let files = FileManager.default.enumerator(at: repoDir, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let url = files?.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func load() throws -> SortformerModels { try load(from: Prefs.liveSpeakerModelsDir) }

    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await download(to: Prefs.liveSpeakerModelsDir, progress: progress)
    }
}

extension LiveSpeakerTracker {
    /// The faces, saved as `live-speakers.json` when recording stops.
    func voices() -> [LiveVoice] {
        faces.faces.sorted { $0.index < $1.index }.map { f in
            LiveVoice(index: f.index, avatar: AvatarLook.accessory(forVoice: f.index).rawValue, seconds: f.talk,
                      segments: f.segments)
        }
    }
}

// MARK: - State for the UI

/// Runs the tracker on its own queue, fed by the recorder's taps.
final class LiveEngine: @unchecked Sendable {
    let systemTap = LiveTap()
    let micTap = LiveTap()
    /// Called on the engine's queue after each tick.
    var onUpdate: ((LiveSnapshot) -> Void)?

    private let queue = DispatchQueue(label: "earl.live", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let tracker = LiveSpeakerTracker()
    private var history = LiveTurnHistory() // U-4
    private let systemResampler = Resampler()
    private let micResampler = Resampler()
    private let lock = NSLock()
    private var _snapshot = LiveSnapshot()
    private var stopped = false
    private var dropped = 0

    /// Latest state, safe to read from any thread (the stage reads it every frame).
    var snapshot: LiveSnapshot { lock.withLock { _snapshot } }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    func setDiarizer(_ diarizer: LiveDiarizing) {
        queue.async { if !self.stopped { self.tracker.diarizer = diarizer } }
    }

    /// Stops and returns the faces found, for `live-speakers.json`.
    func stop() -> [LiveVoice] {
        timer?.cancel()
        timer = nil
        return queue.sync {
            stopped = true
            let voices = tracker.voices()
            tracker.diarizer = nil
            NSLog("Earl: live stage spent %.1f s in the model over %.0f s of call audio; %d samples dropped%@",
                  tracker.modelSeconds, tracker.time, dropped, tracker.lastError.map { "; \($0)" } ?? "")
            return voices
        }
    }

    private func tick() {
        let s = systemTap.drain(), m = micTap.drain()
        dropped += s.dropped + m.dropped
        tracker.process(system: systemResampler.convert(s.samples, rate: s.rate),
                        mic: micResampler.convert(m.samples, rate: m.rate))
        // U-4: the call's voice holds the floor over the mic, which often hears it too.
        let talker: Int? = tracker.remoteTalking ? tracker.mouthVoice : tracker.meTalking ? -1 : nil
        history.update(talker: talker, at: tracker.time)
        let snap = LiveSnapshot(faces: tracker.remoteFaces(), meSeconds: tracker.meTalk, meTalking: tracker.meTalking,
                                micIsEcho: tracker.micIsEcho, mouthVoice: tracker.mouthVoice,
                                turns: history.shown, turnOpen: history.isOpen)
        lock.withLock { _snapshot = snap }
        onUpdate?(snap)
    }
}

/// The stage's state on the main actor. Faces are published at most ten
/// times a second (and only when they change); mouths read `live` directly
/// every frame, like the level meters, so 60 fps never goes through @Published.
@MainActor
final class LiveStage: ObservableObject {
    @Published private(set) var faces: [LiveFace] = LiveSnapshot().faces
    @Published private(set) var meSeconds: Double = 0
    /// "Speaker 2 joined", for a few seconds.
    @Published private(set) var announcement: String?
    /// U-4: the latest turns for the chat band, with ends in whole seconds so
    /// they change about once a second.
    @Published private(set) var turns: [LiveTurn] = []
    /// U-4: the newest turn is still going (its bubble shows typing dots).
    @Published private(set) var turnOpen = false
    private(set) var engine: LiveEngine?
    private var loadTask: Task<Void, Never>?
    private var announcementTask: Task<Void, Never>?

    /// Latest tracker state, for the per-frame mouth animation.
    var live: LiveSnapshot { engine?.snapshot ?? demo ?? LiveSnapshot() }

    /// U-0: a frozen stage for UI snapshots; nil ends it.
    private var demo: LiveSnapshot?

    func showDemo(_ snapshot: LiveSnapshot?) {
        demo = snapshot
        faces = (snapshot ?? LiveSnapshot()).faces.map { f in
            var f = f
            f.isActive = false // as in apply(): the stage reads who talks every frame
            return f
        }
        meSeconds = snapshot?.meSeconds ?? 0
        turns = snapshot?.turns ?? [] // U-4
        turnOpen = snapshot?.turnOpen ?? false
    }

    /// A fresh engine for a new recording; its taps go to the recorder.
    func prepare() -> LiveEngine {
        end()
        let engine = LiveEngine()
        self.engine = engine
        faces = LiveSnapshot().faces
        meSeconds = 0
        announcement = nil
        turns = [] // U-4
        turnOpen = false
        return engine
    }

    /// Starts tracking once capture runs. The model loads off the main actor;
    /// until then, or without it, the call is one "Them" face.
    func start(separate: Bool = Prefs.separateSpeakers) {
        guard let engine else { return }
        engine.onUpdate = { [weak self] snap in
            Task { @MainActor in self?.apply(snap, from: engine) }
        }
        engine.start()
        guard separate, LiveSpeakerModel.isInstalled else { return }
        loadTask = Task.detached(priority: .utility) {
            do {
                let models = try LiveSpeakerModel.load()
                if !Task.isCancelled { engine.setDiarizer(SortformerStream(models: models)) }
            } catch {
                NSLog("Earl: live stage runs without telling voices apart: \(error)")
            }
        }
    }

    /// Stops tracking and saves the faces next to the recording.
    @discardableResult
    func end(saveIn folder: URL? = nil) -> [LiveVoice] {
        loadTask?.cancel()
        loadTask = nil
        guard let engine else { return [] }
        engine.onUpdate = nil
        let voices = engine.stop()
        self.engine = nil
        if let folder { LiveVoice.save(voices, in: folder) }
        return voices
    }

    private func apply(_ snap: LiveSnapshot, from engine: LiveEngine) {
        guard engine === self.engine else { return }
        // Talk time shows whole seconds at most; don't redraw for less.
        let rounded = snap.faces.map { f -> LiveFace in
            var f = f
            f.seconds = f.seconds.rounded()
            f.isActive = false // the stage reads who talks every frame
            return f
        }
        if rounded != faces {
            let before = Set(faces.map(\.voice))
            if rounded.count >= 2, let new = rounded.first(where: { !before.contains($0.voice) }) {
                announce("\(new.label) joined")
            }
            faces = rounded
        }
        if snap.meSeconds.rounded() != meSeconds { meSeconds = snap.meSeconds.rounded() }
        // U-4
        let shown = snap.turns.map { t -> LiveTurn in
            var t = t
            t.end = t.start + t.seconds.rounded()
            return t
        }
        if shown != turns { turns = shown }
        if snap.turnOpen != turnOpen { turnOpen = snap.turnOpen }
    }

    private func announce(_ text: String) {
        announcement = text
        announcementTask?.cancel()
        announcementTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { announcement = nil }
        }
    }
}

// MARK: - Settings

/// Download state of the streaming model, shown in the Speakers card.
@MainActor
final class LiveSpeakerModelState: ObservableObject {
    static let shared = LiveSpeakerModelState()

    @Published private(set) var installedBytes: Int64?
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?
    private var task: Task<Void, Never>?

    init() { refresh() }

    func refresh() {
        installedBytes = LiveSpeakerModel.isInstalled ? LiveSpeakerModel.installedBytes : nil
    }

    func download() {
        guard task == nil else { return }
        error = nil
        progress = 0
        task = Task {
            do {
                try await LiveSpeakerModel.download { p in
                    Task { @MainActor in if self.progress != nil { self.progress = p } }
                }
            } catch {
                if !Task.isCancelled { self.error = "Download failed: \(error.localizedDescription)" }
            }
            progress = nil
            task = nil
            refresh()
        }
    }

    func cancel() { task?.cancel() }

    func delete() {
        try? FileManager.default.trashItem(at: LiveSpeakerModel.repoDir, resultingItemURL: nil)
        refresh()
    }
}

/// The live stage's model, as a row in the Speakers card.
struct LiveSpeakerModelRow: View {
    @ObservedObject private var model = LiveSpeakerModelState.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LiveSpeakerModel.name).font(.settingsRowTitle)
                    Text(LiveSpeakerModel.detail).font(.settingsNote).foregroundStyle(Paper.inkMuted)
                    Text(RecordingView.tilde(LiveSpeakerModel.repoDir)).font(.settingsNote).foregroundStyle(Paper.inkMuted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if let progress = model.progress {
                    ProgressView(value: progress).frame(width: 80)
                    Text("\(Int(progress * 100))%").font(.settingsNote.monospacedDigit()).foregroundStyle(Paper.inkMuted)
                    Button {
                        model.cancel()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Cancel download")
                } else if let bytes = model.installedBytes {
                    StatusLabel(kind: .ok, text: "Downloaded").font(.settingsNote)
                    Text(Format.bytes(bytes)).font(.settingsNote.monospacedDigit()).foregroundStyle(Paper.inkMuted)
                    Button {
                        model.delete()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Paper.inkMuted)
                    .help("Move the live speaker model to the Trash")
                } else {
                    Button("Download \(LiveSpeakerModel.approxSize)") { model.download() }
                        .buttonStyle(.paperSecondary)
                        .controlSize(.small)
                }
            }
            if let error = model.error {
                StatusLabel(kind: .attention, text: error).font(.settingsNote)
            }
        }
        .onAppear { model.refresh() }
    }
}

import EarlCore
import EarlAudio
import EarlStages
import EarlFluid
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
    /// L-1: words for the turns, when the live transcript is on.
    private var captioner: LiveCaptioner?
    private var captioned: [LiveTurn] = []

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

    /// L-1: from now on, turns carry what was said.
    func setCaptioner(_ captioner: LiveCaptioner, then attached: @escaping @Sendable () -> Void = {}) {
        queue.async {
            guard !self.stopped else { return }
            self.captioner = captioner
            attached()
        }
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
            if let captioner {
                NSLog("Earl: live transcript dropped %.1f s behind the model, %d quiet resets%@",
                      Double(captioner.drops) / 16000, captioner.resets, captioner.failure.map { "; \($0)" } ?? "")
            }
            captioner = nil
            return voices
        }
    }

    private func tick() {
        let s = systemTap.drain(), m = micTap.drain()
        dropped += s.dropped + m.dropped
        let system = systemResampler.convert(s.samples, rate: s.rate), mic = micResampler.convert(m.samples, rate: m.rate)
        let sliceStart = tracker.time
        tracker.process(system: system, mic: mic)
        // L-1: queues only, never waits for the model; words keep the call's clock.
        captioner?.feed(system: system, mic: mic, at: sliceStart)
        // U-4: the call's voice holds the floor over the mic, which often hears it too.
        let talker: Int? = tracker.remoteTalking ? tracker.mouthVoice : tracker.meTalking ? -1 : nil
        history.update(talker: talker, at: tracker.time)
        var turns = history.shown
        if let captioner { // L-1
            let words = captioner.words
            turns = LiveCaptioner.caption(turns, them: words.them, me: words.me, previous: captioned)
            captioned = turns
        }
        let snap = LiveSnapshot(faces: tracker.remoteFaces(), meSeconds: tracker.meTalk, meTalking: tracker.meTalking,
                                micIsEcho: tracker.micIsEcho, mouthVoice: tracker.mouthVoice,
                                turns: turns, turnOpen: history.isOpen)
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
    /// L-1: the live transcript is running (its models loaded).
    @Published private(set) var captioning = false
    private(set) var engine: LiveEngine?
    private var loadTask: Task<Void, Never>?
    private var captionTask: Task<Void, Never>?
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
        captioning = false
        return engine
    }

    /// Starts tracking once capture runs. The model loads off the main actor;
    /// until then, or without it, the call is one "Them" face.
    func start(separate: Bool = Prefs.separateSpeakers, transcript: NemotronStream.Model? = Engines().liveTranscriptModel()) {
        guard let engine else { return }
        engine.onUpdate = { [weak self] snap in
            Task { @MainActor in self?.apply(snap, from: engine) }
        }
        engine.start()
        // L-1: one stream per track over one copy of the model; until they
        // load, turns show dots only.
        if let transcript {
            captionTask = Task.detached(priority: .utility) { [weak self] in
                do {
                    let streams = try await NemotronStream.streams(2, model: transcript)
                    try Task.checkCancellation()
                    engine.setCaptioner(LiveCaptioner(them: streams[0], me: streams[1])) {
                        Task { @MainActor in if self?.engine === engine { self?.captioning = true } }
                    }
                } catch is CancellationError {
                } catch {
                    NSLog("Earl: recording without a live transcript: \(error)")
                }
            }
        }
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
        captionTask?.cancel()
        captionTask = nil
        captioning = false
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

/// The live stage's model, as a row in the Speakers card.
struct LiveSpeakerModelRow: View {
    @ObservedObject private var downloads = ModelDownloads.shared

    var body: some View {
        ModelRow(slot: downloads.slot(FluidModel.liveSpeakers), title: LiveSpeakerModel.name, detail: LiveSpeakerModel.detail,
                 size: LiveSpeakerModel.approxSize, trashHelp: "Move the live speaker model to the Trash")
    }
}

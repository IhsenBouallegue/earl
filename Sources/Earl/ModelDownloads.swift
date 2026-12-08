import EarlFluid
import EarlStages
import Foundation

/// E-1: the download state of every model, by `DownloadableModel.id`. Settings
/// rows, onboarding and `Engine` all read this one store.
@MainActor
final class ModelDownloads: ObservableObject {
    static let shared = ModelDownloads(models: [FluidModel.speakers, FluidModel.liveSpeakers, FluidModel.parakeet,
                                                         NemotronStream.Model(modelsDir: Prefs.modelsDir)])
    /// Parakeet Ultra's id: downloading it chooses it, deleting it falls back to Whisper.
    static let parakeetID = "parakeet"

    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var installed: [String: Int64] = [:]

    private let defaults: UserDefaults
    private var tasks: [String: Task<Void, Never>] = [:]

    /// `models`: whose sizes to read now, so a row never shows "Download" for a ready model.
    init(defaults: UserDefaults = Prefs.defaults, models: [any DownloadableModel] = []) {
        self.defaults = defaults
        for model in models { refresh(model) }
    }

    func isBusy(_ id: String) -> Bool { tasks[id] != nil || progress[id] != nil }

    /// Starts a download unless one runs; `then` gets nil on success, the error
    /// otherwise (`CancellationError` when cancelled).
    func download(_ model: any DownloadableModel, then done: @escaping @MainActor (Error?) -> Void = { _ in }) {
        let id = model.id
        guard tasks[id] == nil else { return }
        errors[id] = nil
        progress[id] = 0
        tasks[id] = Task {
            var failure: Error?
            do {
                try await model.download { p in
                    Task { @MainActor in
                        if let task = self.tasks[id], !task.isCancelled, self.progress[id] != nil { self.progress[id] = p }
                    }
                }
            } catch {
                failure = error
            }
            // A download that finished before it saw the cancel counts as done.
            let cancelled = Task.isCancelled && (failure != nil || !model.isInstalled)
            progress[id] = nil
            tasks[id] = nil
            if cancelled {
                // Nothing half installed: a partial folder or file goes.
                if !model.isInstalled { try? FileManager.default.removeItem(at: model.location) }
                refresh(model)
                done(CancellationError())
                return
            }
            if let failure {
                errors[id] = "Download failed: \(failure.localizedDescription)"
            } else if id == Self.parakeetID {
                defaults.set(TranscriptionEngine.parakeetUltra.rawValue, forKey: Prefs.Key.transcriptionEngine)
            }
            refresh(model)
            done(failure)
        }
    }

    /// The row stays busy until the download has stopped and cleaned up.
    func cancel(_ id: String) {
        guard let task = tasks[id] else { progress[id] = nil; return }
        task.cancel()
    }

    /// To the Trash. Deleting the chosen transcriber's model goes back to Whisper.
    func delete(_ model: any DownloadableModel) {
        if (try? FileManager.default.trashItem(at: model.location, resultingItemURL: nil)) == nil {
            try? FileManager.default.removeItem(at: model.location)
        }
        if model.id == Self.parakeetID,
           defaults.string(forKey: Prefs.Key.transcriptionEngine) == TranscriptionEngine.parakeetUltra.rawValue {
            defaults.set(TranscriptionEngine.whisper.rawValue, forKey: Prefs.Key.transcriptionEngine)
        }
        installed[model.id] = nil
    }

    func refresh(_ model: any DownloadableModel) {
        installed[model.id] = model.isInstalled ? model.installedBytes : nil
    }

    /// Progress that isn't a download: an import being copied in, or the demo's pretend download.
    func show(_ id: String, progress value: Double?) { progress[id] = value }

    /// One model's slice of the store, for a settings row.
    func slot(_ model: any DownloadableModel) -> ModelSlot { ModelSlot(model: model, downloads: self) }
}

/// A row's view of one model in `ModelDownloads`.
@MainActor
struct ModelSlot {
    let model: any DownloadableModel
    let downloads: ModelDownloads

    var progress: Double? { downloads.progress[model.id] }
    var error: String? { downloads.errors[model.id] }
    var installedBytes: Int64? { downloads.installed[model.id] }
    func download() { downloads.download(model) }
    func cancel() { downloads.cancel(model.id) }
    func delete() { downloads.delete(model) }
    func refresh() { downloads.refresh(model) }
}

/// FluidAudio's model folders in Earl's models folder.
struct FluidModel: DownloadableModel {
    let id: String
    let name: String
    let location: URL
    let installedCheck: @Sendable () -> Bool
    let fetch: @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void

    var isInstalled: Bool { installedCheck() }
    var installedBytes: Int64? { isInstalled ? Self.folderBytes(location) : nil }
    func download(progress: @escaping @Sendable (Double) -> Void) async throws { try await fetch(progress) }

    static func folderBytes(_ folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let url = files?.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    /// pyannote + WeSpeaker, for telling voices apart after the call.
    static var speakers: FluidModel {
        let diarizer = Diarizer()
        return FluidModel(id: "speakers", name: Diarizer.modelName, location: diarizer.repoDir,
                          installedCheck: { diarizer.isInstalled }, fetch: { try await diarizer.download(progress: $0) })
    }

    /// Streaming Sortformer, for the faces while recording.
    static var liveSpeakers: FluidModel {
        let dir = Prefs.liveSpeakerModelsDir
        return FluidModel(id: "live-speakers", name: LiveSpeakerModel.name, location: LiveSpeakerModel.repoDir(in: dir),
                          installedCheck: { LiveSpeakerModel.isInstalled(in: dir) },
                          fetch: { try await LiveSpeakerModel.download(to: dir, progress: $0) })
    }

    /// Parakeet Ultra, the other transcriber.
    static var parakeet: FluidModel {
        let dir = Prefs.parakeetModelsDir
        return FluidModel(id: ModelDownloads.parakeetID, name: ParakeetEngine.modelName, location: ParakeetEngine.repoDir(in: dir),
                          installedCheck: { ParakeetEngine.isInstalled(in: dir) },
                          fetch: { try await ParakeetEngine.download(to: dir, progress: $0) })
    }
}

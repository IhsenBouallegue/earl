import EarlCore
import EarlAudio
import EarlLLM
import AppKit
import AVFoundation
import Combine
import EarlStages
import CoreGraphics
import Foundation

/// Everything the "Under the Hood" page shows: permissions, the Whisper setup,
/// the local AI server and storage use. Refreshed on demand.
@MainActor
final class Engine: ObservableObject {
    enum Permission { case granted, denied, notAsked }

    @Published private(set) var microphone: Permission = .notAsked
    @Published private(set) var screenAudio: Permission = .notAsked
    @Published private(set) var microphoneName: String?
    /// D-2: the Mac's administrator decides about the microphone (a privacy profile).
    @Published private(set) var microphoneRestricted = false
    /// D-2: asked for screen audio in this run; macOS only turns it on after a restart.
    @Published private(set) var screenAudioAskedThisRun = false

    @Published private(set) var whisperVersion: String?
    @Published private(set) var whisperInstalled = false
    @Published private(set) var installedModels: [String: Int64] = [:] // file name -> bytes
    @Published private(set) var vadInstalled = false
    /// D-3: built-in note writers on this Mac: file name -> bytes.
    @Published private(set) var builtInInstalled: [String: Int64] = [:]

    /// D-3: what writes the notes: LM Studio, Ollama, the built-in engine, the user's server, or nothing yet.
    @Published private(set) var notesBackend: NotesBackend = NotesEngine.current
    /// What Earl found last on each writer, for the writer list in Settings.
    @Published private(set) var found: FoundServers?
    @Published private(set) var server = Summarizer.ServerStatus(reachable: false, isLMStudio: false, models: [])
    @Published private(set) var checkedServer = false
    @Published private(set) var startingServer = false

    @Published private(set) var storageBytes: Int64 = 0
    @Published private(set) var audioBytes: Int64 = 0
    @Published private(set) var meetingCount = 0

    /// Active model downloads: file name -> progress 0...1 (E-1: kept by ModelDownloads).
    var downloads: [String: Double] { ModelDownloads.shared.progress }
    @Published var downloadError: String?
    /// D-3: why a download failed, by file, so each card (and onboarding step)
    /// shows only its own file's failure.
    var downloadFailures: [String: String] { ModelDownloads.shared.errors }

    /// Result of the Test button.
    @Published private(set) var testOutput = ""
    @Published private(set) var testSpeed: Double?
    @Published private(set) var testRunning = false
    @Published private(set) var testError: String?

    private var forwarding: AnyCancellable?

    /// Views watching Engine redraw when a download moves.
    init() {
        forwarding = ModelDownloads.shared.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var selectedModel: LLMModel? { server.models.first { $0.id == notesModel } }

    /// The model the notes are written with.
    var notesModel: String { NotesEngine.model(for: notesBackend, fallback: Prefs.llmModel) }

    /// The notes server's URL; the setting while the built-in one isn't running.
    var notesURL: String { NotesEngine.baseURL(for: notesBackend) ?? Prefs.llmURL }

    func refresh(meetings: [Meeting]) async {
        refreshLocal(meetings: meetings)
        await refreshNotesBackend()
        server = await serverStatus()
        checkedServer = true
    }

    /// The notes server as the Summaries card shows it. D-3: the built-in one
    /// is running when BuiltInServer runs it, whatever the URL setting says.
    private func serverStatus() async -> Summarizer.ServerStatus {
        guard notesBackend.isBuiltIn else { return await Summarizer.serverStatus(baseURL: notesURL) }
        return Summarizer.ServerStatus(reachable: await BuiltInServer.shared.runningModel != nil, isLMStudio: false, models: [])
    }

    /// D-3: looks for LM Studio and Ollama on this Mac and applies the choice.
    func refreshNotesBackend() async {
        adopt(await NotesEngine.resolve())
    }

    /// D-3: a choice made elsewhere (processing a meeting resolves again), shown at once.
    func adopt(_ backend: NotesBackend) {
        if backend != notesBackend { notesBackend = backend }
        if let f = NotesEngine.found, f != found { found = f }
    }

    /// Picks the note writer in Settings; it shows, and runs, at once.
    func pick(_ writer: NotesWriter) async {
        Prefs.notesWriter = writer
        await refreshNotesBackend()
        server = await serverStatus()
    }

    /// Adds a server to the writer list and picks it.
    func addServer(_ server: NotesServer) async {
        Prefs.notesServers = Prefs.notesServers + [server]
        await pick(.server(id: server.id))
    }

    /// Takes a server off the list; Earl chooses again if it was the one picked.
    func removeServer(_ id: String) async {
        Prefs.notesServers = Prefs.notesServers.filter { $0.id != id }
        if Prefs.notesWriter == .server(id: id) { Prefs.notesWriter = .automatic }
        await refreshNotesBackend()
        server = await serverStatus()
    }

    func refreshLocal(meetings: [Meeting]? = nil) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: microphone = .granted
        case .notDetermined: microphone = .notAsked
        default: microphone = .denied
        }
        microphoneRestricted = AVCaptureDevice.authorizationStatus(for: .audio) == .restricted
        screenAudio = CGPreflightScreenCaptureAccess() ? .granted : .notAsked
        microphoneName = Recorder.microphoneName

        let fm = FileManager.default
        whisperInstalled = fm.isExecutableFile(atPath: Prefs.whisperPath)
        // Homebrew installs into .../Cellar/<formula>/<version>/bin; read the version from the path.
        let resolved = URL(fileURLWithPath: Prefs.whisperPath).resolvingSymlinksInPath().pathComponents
        if Prefs.whisperPath == Prefs.bundledHelper("whisper-cli") {
            whisperVersion = Bundle.main.object(forInfoDictionaryKey: "EarlWhisperVersion") as? String
        } else if let i = resolved.firstIndex(of: "Cellar"), resolved.count > i + 2 {
            whisperVersion = resolved[i + 2]
        } else {
            whisperVersion = nil
        }

        var models: [String: Int64] = [:]
        let urls = (try? fm.contentsOfDirectory(at: Prefs.modelsDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        for url in urls where url.lastPathComponent.hasPrefix("ggml-") && !url.lastPathComponent.contains("silero") {
            models[url.lastPathComponent] = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        installedModels = models
        vadInstalled = fm.fileExists(atPath: Prefs.vadModel)
        var notes: [String: Int64] = [:]
        for model in BuiltInModel.known where model.fileURL != nil { notes[model.file] = model.bytes }
        if notes != builtInInstalled { builtInInstalled = notes }

        if let meetings {
            storageBytes = meetings.reduce(0) { $0 + $1.totalBytes }
            audioBytes = meetings.reduce(0) { $0 + $1.audioBytes }
            meetingCount = meetings.count
        }
    }

    /// U-0: a healthy, fixed setup for UI snapshots, without probing this Mac.
    func showDemo(whisperModels: [String: Int64], server: Summarizer.ServerStatus, meetings: [Meeting],
                  notesBackend: NotesBackend = .lmStudio(model: "google/gemma-4-e4b"), builtIn: [String: Int64] = [:],
                  found: FoundServers? = nil) {
        self.notesBackend = notesBackend
        // The writer list: LM Studio running, Ollama off, and any server added (running).
        let servers = Prefs.notesServers
        self.found = found ?? FoundServers(
            writer: Prefs.notesWriter, servers: servers,
            serverModels: Dictionary(uniqueKeysWithValues: servers.map { ($0.id, ["org/served-model"]) }),
            lmStudioModels: notesBackend.isLMStudio ? [LMStudioModel(type: "llm", key: "google/gemma-4-e4b")] : nil,
            lmStudioInstalled: true, ollamaModels: nil, builtInDownloaded: [])
        builtInInstalled = builtIn
        NotesEngine.current = notesBackend
        microphone = .granted
        screenAudio = .granted
        microphoneName = "MacBook Pro Microphone"
        whisperInstalled = true
        whisperVersion = "1.7.6"
        installedModels = whisperModels
        vadInstalled = true
        self.server = server
        checkedServer = true
        storageBytes = meetings.reduce(0) { $0 + $1.totalBytes }
        audioBytes = meetings.reduce(0) { $0 + $1.audioBytes }
        meetingCount = meetings.count
    }

    /// U-0: a download in progress, for snapshots.
    func showDemoDownload(file: String, progress: Double) { ModelDownloads.shared.show(file, progress: progress) }

    // MARK: - Setup (D-2)

    /// What's left before the first meeting, as SetupGuide sees it.
    var setupState: SetupState {
        // With Parakeet Ultra chosen and downloaded, Whisper isn't needed.
        let engines = Engines()
        let files = Engines.setupFiles(usesReadyParakeet: engines.usesReadyParakeet, whisperHelper: whisperInstalled,
                                       whisperModel: FileManager.default.fileExists(atPath: engines.whisperModel),
                                       vad: vadInstalled)
        return SetupState(transcriberPresent: files.transcriberPresent, transcriberReady: files.transcriberReady,
                   speakerModelsPresent: Diarizer().isInstalled,
                   microphone: microphone, microphoneRestricted: microphoneRestricted,
                   screenAudio: screenAudio, screenAudioAskedThisRun: screenAudioAskedThisRun,
                   notesReady: SetupState.notesReady(summariesEnabled: Prefs.summariesEnabled, backend: notesBackend))
    }

    /// Shows macOS's microphone question (only the first time; after that it's System Settings).
    func requestMicrophone() async {
        _ = await Recorder.requestMicrophoneAccess()
        refreshLocal()
    }

    /// Puts Earl in the Screen & System Audio Recording list and opens that pane.
    /// The switch only takes effect after a restart, which the next launch remembers.
    func requestScreenAudio() {
        CGRequestScreenCaptureAccess()
        Self.openPrivacySettings("Privacy_ScreenCapture")
        screenAudioAskedThisRun = true
        Prefs.defaults.set(true, forKey: Prefs.Key.screenAudioAsked)
    }

    static func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Starts a fresh copy of Earl, then quits this one.
    func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            guard error == nil else { return } // never quit without a new copy running
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    func startServer() async {
        startingServer = true
        await Summarizer.startLMStudioServer()
        await refreshNotesBackend()
        server = await serverStatus()
        startingServer = false
    }

    func runTest() async {
        testRunning = true
        testOutput = ""
        testSpeed = nil
        testError = nil
        await refreshNotesBackend() // D-3: the model just picked, not the one from the last look
        do {
            let speed = try await Summarizer().test { [weak self] event in
                switch event {
                case .progress(let text, let thinking, _, let perSecond):
                    self?.testOutput = text.isEmpty && thinking > 0 ? "Thinking… (\(thinking) characters)" : text
                    self?.testSpeed = perSecond
                case .status(let s): self?.testOutput = s
                case .newPass: break
                }
            }
            testSpeed = speed ?? testSpeed
        } catch {
            testError = error.localizedDescription
        }
        testRunning = false
        server = await serverStatus()
    }

    // MARK: - Model downloads

    /// One file Earl downloads into its models folder: a transcription model or the built-in note writer.
    struct ModelFile: Equatable {
        var file: String
        var name: String
        var url: URL
        var sha256: String
        var destination: URL

        init(_ option: WhisperModelOption) {
            self.init(file: option.file, name: option.name, url: option.url, sha256: option.sha256,
                      destination: URL(fileURLWithPath: option.path))
        }

        init(_ model: BuiltInModel) {
            self.init(file: model.file, name: model.name, url: model.url, sha256: model.sha256, destination: model.path)
        }

        init(file: String, name: String, url: URL, sha256: String, destination: URL) {
            self.file = file
            self.name = name
            self.url = url
            self.sha256 = sha256
            self.destination = destination
        }

        /// The file a checksum belongs to: a transcription model, else a built-in note writer.
        static func matching(sha256: String) -> ModelFile? {
            WhisperModelOption.matching(sha256: sha256).map(ModelFile.init) ?? BuiltInModel.matching(sha256: sha256).map(ModelFile.init)
        }
    }

    func download(_ option: WhisperModelOption) { download(ModelFile(option)) }

    /// D-3: the built-in note writer, checked against its SHA-256 like the transcription models.
    func download(_ model: BuiltInModel) { download(ModelFile(model)) }

    private func download(_ item: ModelFile) {
        downloadError = nil
        ModelDownloads.shared.download(item) { [weak self] error in
            guard let self else { return }
            if let error, !(error is CancellationError) {
                self.downloadError = "Download of \(item.name) failed: \(error.localizedDescription)"
            }
            self.refreshLocal()
            if error == nil, BuiltInModel.matching(sha256: item.sha256) != nil { Task { await self.refreshNotesBackend() } }
        }
    }

    /// D-2: install a model file the user already has (from a colleague or a drive), matched by checksum:
    /// a transcription model or, D-3, the built-in note writer.
    /// The task ends when the file is in place or `downloadError` says why not.
    @discardableResult
    func importModel(from url: URL) -> Task<Void, Never> {
        downloadError = nil
        return Task { [weak self] in
            let hash = await Task.detached { try? ModelFiles.sha256(of: url) }.value
            guard let self else { return }
            guard let hash else { self.downloadError = "Earl couldn't read that file."; return }
            guard let item = ModelFile.matching(sha256: hash) else {
                self.downloadError = "That file isn't one of Earl's models."
                return
            }
            guard !ModelDownloads.shared.isBusy(item.file) else {
                self.downloadError = "Earl is already downloading this file."
                return
            }
            // D-3: a larger tier's note writer would make this Mac swap.
            if let model = BuiltInModel.matching(sha256: hash),
               let refusal = BuiltInModel.importRefusal(model, memory: ProcessInfo.processInfo.physicalMemory) {
                self.downloadError = refusal
                return
            }
            ModelDownloads.shared.show(item.file, progress: 1)
            let failure: String? = await Task.detached {
                do { try ModelFiles.install(from: url, to: item.destination, sha256: item.sha256); return nil }
                catch { return error.localizedDescription }
            }.value
            ModelDownloads.shared.show(item.file, progress: nil)
            if let failure {
                self.downloadError = "Couldn't add \(item.name): \(failure)"
            } else if let option = WhisperModelOption.matching(sha256: hash),
                      let path = Self.whisperPreference(afterImporting: option,
                                                        chosenExists: FileManager.default.fileExists(atPath: Prefs.whisperModel)) {
                // Like a download: the chosen model is gone, so the one just added becomes it.
                Prefs.defaults.set(path, forKey: Prefs.Key.whisperModel)
            }
            self.refreshLocal()
            if failure == nil, BuiltInModel.matching(sha256: hash) != nil { await self.refreshNotesBackend() }
        }
    }

    /// The transcription model to choose after adding `option` by hand: it, when the
    /// chosen one isn't on this Mac; nil (keep the choice) otherwise, or for silence detection.
    nonisolated static func whisperPreference(afterImporting option: WhisperModelOption, chosenExists: Bool) -> String? {
        option == .vad || chosenExists ? nil : option.path
    }

    func cancelDownload(_ option: WhisperModelOption) { cancelDownload(file: option.file) }

    func cancelDownload(_ model: BuiltInModel) { cancelDownload(file: model.file) }

    /// D-3: why this note writer's download failed, if it did.
    func downloadFailure(_ model: BuiltInModel) -> String? { downloadFailures[model.file] }

    /// The last failed transcription download, for the Transcription card.
    var whisperDownloadFailure: String? {
        (WhisperModelOption.all + [.vad]).lazy.compactMap { self.downloadFailures[$0.file] }.first
    }

    private func cancelDownload(file: String) { ModelDownloads.shared.cancel(file) }

    func deleteModel(_ option: WhisperModelOption) {
        ModelDownloads.shared.delete(ModelFile(option))
        installedModels[option.file] = nil
    }

    /// D-3: the built-in note writer to the Trash; notes then need LM Studio, Ollama or a new download.
    func deleteModel(_ model: BuiltInModel) async {
        ModelDownloads.shared.delete(ModelFile(model))
        builtInInstalled[model.file] = nil
        // Its server holds the deleted file in memory: stop it now unless a
        // meeting is being processed (then the idle stop does it later).
        if await BuiltInServer.shared.runningModel == model.path.path { await BuiltInServer.shared.stopUnlessBusy() }
        await refreshNotesBackend()
        server = await serverStatus()
    }
}

/// E-1: a Whisper file or the built-in note writer, downloaded with its checksum checked.
extension Engine.ModelFile: DownloadableModel {
    var id: String { file }
    var location: URL { destination }
    var isInstalled: Bool { FileManager.default.fileExists(atPath: destination.path) }
    var installedBytes: Int64? {
        (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value
    }

    func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        let running = RunningDownload()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                let downloader = Downloader(url: url, destination: destination, expectedSHA256: sha256, onProgress: progress) { error in
                    if let error { done.resume(throwing: error) } else { done.resume() }
                }
                running.start(downloader)
            }
        } onCancel: {
            running.cancel()
        }
    }
}

/// The downloader behind a task, so cancelling the task stops it (even before it started).
final class RunningDownload: @unchecked Sendable {
    private let lock = NSLock()
    private var downloader: Downloader?
    private var cancelled = false

    func start(_ d: Downloader) {
        lock.lock(); downloader = d; let stop = cancelled; lock.unlock()
        d.start()
        if stop { d.cancel() }
    }

    func cancel() {
        lock.lock(); cancelled = true; let d = downloader; lock.unlock()
        d?.cancel()
    }
}

/// Downloads one file with progress reporting. `completion` runs exactly once,
/// with the error (a cancelled download's too) or nil.
final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let url: URL
    private let destination: URL
    private let expectedSHA256: String?
    private let onProgress: (Double) -> Void
    private let completion: (Error?) -> Void
    private var session: URLSession?
    private let lock = NSLock()
    private var finished = false

    init(url: URL, destination: URL, expectedSHA256: String?, onProgress: @escaping (Double) -> Void, completion: @escaping (Error?) -> Void) {
        self.url = url
        self.destination = destination
        self.expectedSHA256 = expectedSHA256
        self.onProgress = onProgress
        self.completion = completion
    }

    func start() {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: url).resume()
    }

    func cancel() {
        session?.invalidateAndCancel()
    }

    private func finish(_ error: Error?) {
        lock.lock(); let first = !finished; finished = true; lock.unlock()
        if first { completion(error) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            finish(PipelineError.message("HTTP \(status)"))
            session.finishTasksAndInvalidate()
            return
        }
        do {
            if let expectedSHA256 {
                onProgress(1) // "Checking…" while the file is hashed (delegate queue, off the main thread)
                try ModelFiles.verify(location, sha256: expectedSHA256)
            }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finish(nil)
        } catch {
            finish(error)
        }
        session.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(error) }
    }
}

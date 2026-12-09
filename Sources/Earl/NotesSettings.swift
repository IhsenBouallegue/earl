import EarlCore
import EarlLLM
import Foundation
import Synchronization

// E-1: the notes engine's settings. The clients, prompts and backend types are
// in EarlLLM; what Earl reads from Prefs to choose and run them is here.

extension NotesEngine {
    /// The backend in use: what `discover` and `choose` found last. Until the
    /// first look, what the settings say (the server picked, else LM Studio),
    /// so nothing changes for anyone before Earl has checked.
    static var current: NotesBackend {
        get { cache.withLock { $0 ?? fallback } }
        set { cache.withLock { $0 = newValue } }
    }
    private static let cache = Mutex<NotesBackend?>(nil)

    static var fallback: NotesBackend {
        if case .server(let id) = Prefs.notesWriter, let server = Prefs.notesServers.first(where: { $0.id == id }) {
            return .custom(url: server.url)
        }
        return .lmStudio(model: Prefs.llmModel)
    }

    /// What `discover` found last, for the writer list in Settings.
    static var found: FoundServers? {
        get { foundCache.withLock { $0 } }
        set { foundCache.withLock { $0 = newValue } }
    }
    private static let foundCache = Mutex<FoundServers?>(nil)

    /// Looks for servers on this Mac, chooses, and remembers the choice.
    @discardableResult
    static func resolve() async -> NotesBackend {
        let f = await discover()
        let backend = choose(f, memory: ProcessInfo.processInfo.physicalMemory, preferredModel: Prefs.llmModel)
        found = f
        current = backend
        return backend
    }

    /// Asks LM Studio and Ollama on this Mac and each server the user added,
    /// side by side, a second or so each, and looks for built-in models on
    /// disk. Beyond localhost, only the servers the user added.
    static func discover(lmStudioURL: String = lmStudioURL, ollamaURL: String = ollamaURL,
                         lmStudioInstalled: Bool = Summarizer.hasLMStudio,
                         builtIn: [BuiltInModel] = BuiltInModel.downloaded,
                         writer: NotesWriter = Prefs.notesWriter,
                         servers: [NotesServer] = Prefs.notesServers,
                         llmModelStored: Bool = Prefs.llmModelStored) async -> FoundServers {
        async let lm: [LMStudioModel]? = isLocal(lmStudioURL) ? LMStudioModels.list(baseURL: lmStudioURL, timeout: 1) : nil
        async let ollama: [OllamaModel]? = ollamaTags(ollamaURL)
        let listed = await withTaskGroup(of: (String, [String]?).self) { group in
            for server in servers { group.addTask { (server.id, await serverModels(server.url)) } }
            var listed: [String: [String]] = [:]
            for await (id, models) in group { if let models { listed[id] = models } }
            return listed
        }
        return FoundServers(writer: writer, servers: servers, serverModels: listed,
                            lmStudioModels: await lm, lmStudioInstalled: lmStudioInstalled,
                            ollamaModels: await ollama, builtInDownloaded: builtIn, llmModelStored: llmModelStored)
    }
}

extension SetupState {
    /// Notes are ready when they're turned off ("Not Now") or something writes them.
    static func notesReady(summariesEnabled: Bool, backend: NotesBackend) -> Bool {
        !summariesEnabled || backend != .none
    }
}

extension BuiltInModel {
    /// "5.3 GB", as Finder counts.
    var approxSize: String { OnboardingCopy.size(bytes) }
    /// Where the file lives: `models/llm/` beside the transcription models.
    var path: URL { path(in: Prefs.modelsDir) }
    /// The model file for the built-in server; nil until it's all there.
    var fileURL: URL? { fileURL(in: Prefs.modelsDir) }
    /// The built-in models whose file is on this Mac.
    static var downloaded: [BuiltInModel] { known.filter { $0.fileURL != nil } }
}

extension BuiltInServer {
    static let shared = BuiltInServer(executable: Prefs.bundledHelper("llama-server"),
                                      pidFile: Prefs.supportDir.appendingPathComponent("llama-server.pid"),
                                      log: Prefs.supportDir.appendingPathComponent("llama-server.log"),
                                      modelsDir: Prefs.modelsDir)

    /// At quit, without waiting on the actor: the shared server's PID file.
    nonisolated static func killOrphan() {
        killOrphan(pidFile: Prefs.supportDir.appendingPathComponent("llama-server.pid"))
    }
}

extension Summarizer {
    /// D-3: the backend Earl chose (LM Studio, Ollama, built in, or the
    /// user's own server), the vocabulary and the reasoning setting.
    init() {
        let model = NotesEngine.model(for: NotesEngine.current, fallback: Prefs.llmModel)
        self.init(baseURL: NotesEngine.baseURL(for: NotesEngine.current) ?? Prefs.llmURL, model: model,
                  backend: NotesEngine.current, builtInServer: .shared,
                  vocabulary: VocabularyPrompt.fitting(Prefs.vocabularyTerms), reasoning: Prefs.notesThinking(model))
        tidyListening = NotesTidy.withoutInvitations
    }
}

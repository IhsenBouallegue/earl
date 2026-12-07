import EarlCore
import EarlLLM
import EarlStages
import Foundation
import Synchronization

// E-1: the notes engine's settings. The clients, prompts and backend types are
// in EarlLLM; what Earl reads from Prefs to choose and run them is here.

extension NotesEngine {
    /// The backend in use: what `discover` and `choose` found last. Until the
    /// first look, what the settings say (the user's URL, else LM Studio),
    /// so nothing changes for anyone before Earl has checked.
    static var current: NotesBackend {
        get { cache.withLock { $0 ?? fallback } }
        set { cache.withLock { $0 = newValue } }
    }
    private static let cache = Mutex<NotesBackend?>(nil)

    static var fallback: NotesBackend {
        userURL(stored: Prefs.llmURL).map { .custom(url: $0) } ?? .lmStudio(model: Prefs.llmModel)
    }

    /// Looks for servers on this Mac, chooses, and remembers the choice.
    @discardableResult
    static func resolve() async -> NotesBackend {
        let found = await discover()
        let backend = choose(found, memory: ProcessInfo.processInfo.physicalMemory, preferredModel: Prefs.llmModel)
        current = backend
        return backend
    }

    /// Asks LM Studio and Ollama on this Mac, side by side, a second each,
    /// and looks for built-in models on disk. Never anything beyond localhost.
    static func discover(lmStudioURL: String = lmStudioURL, ollamaURL: String = ollamaURL,
                         lmStudioInstalled: Bool = Summarizer.hasLMStudio,
                         builtIn: [BuiltInModel] = BuiltInModel.downloaded,
                         userURL: String? = NotesEngine.userURL(stored: Prefs.llmURL),
                         llmModelStored: Bool = Prefs.llmModelStored) async -> FoundServers {
        async let lm: [LMStudioModel]? = isLocal(lmStudioURL) ? LMStudioModels.list(baseURL: lmStudioURL, timeout: 1) : nil
        async let ollama: [OllamaModel]? = ollamaTags(ollamaURL)
        return FoundServers(userURL: userURL, lmStudioModels: await lm, lmStudioInstalled: lmStudioInstalled,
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

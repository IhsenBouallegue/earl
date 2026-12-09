import EarlCore
import EarlStages
import Foundation
import Synchronization

/// A model as `ollama` lists it (`/api/tags`).
package struct OllamaModel: Decodable, Equatable {
    package var name: String
    package var size: Int64

    package init(name: String, size: Int64) {
        self.name = name
        self.size = size
    }
}

/// D-3: the note writer Earl downloads when a Mac has no LM Studio or Ollama
/// models, one per memory tier, chosen by the notes eval (docs/benchmarks.md).
/// Run by the bundled llama-server (BuiltInServer).
package struct BuiltInModel: Equatable, Hashable, Sendable {
    package let id: String
    package let name: String
    package let file: String
    package let url: URL
    package let sha256: String
    package let bytes: Int64
    /// The smallest Mac (GB of memory) this tier is for.
    package let minMemoryGB: Int
    /// Extra llama-server flags this model needs.
    package let serverFlags: [String]

    package init(id: String, name: String, repo: String, file: String, sha256: String, bytes: Int64, minMemoryGB: Int,
         serverFlags: [String] = []) {
        self.id = id
        self.name = name
        self.file = file
        url = URL(string: "https://huggingface.co/\(repo)/resolve/main/\(file)")!
        self.sha256 = sha256
        self.bytes = bytes
        self.minMemoryGB = minMemoryGB
        self.serverFlags = serverFlags
    }

    // The 8/16/32 GB tiers ship at ~98.9 % owners (no model under 27B reached 100 %): docs/benchmarks.md, D-3.
    package static let all: [BuiltInModel] = [
        // Notes eval, 2026-10-14 (docs/benchmarks.md): the best owners and German per tier.
        BuiltInModel(id: "qwen3.5-4b", name: "Qwen3.5 4B", repo: "lmstudio-community/Qwen3.5-4B-GGUF",
                     file: "Qwen3.5-4B-Q4_K_M.gguf",
                     sha256: "25082a7dd3776cc3c741c6347d3bd04523f05796607b3fbc32fa3a25dfa1418c",
                     bytes: 2_707_513_696, minMemoryGB: 8),
        BuiltInModel(id: "qwen3.5-9b", name: "Qwen3.5 9B", repo: "lmstudio-community/Qwen3.5-9B-GGUF",
                     file: "Qwen3.5-9B-Q4_K_M.gguf",
                     sha256: "cd76ec205963b3b33350093e6904d9de16c4e666fd104e1f632d25c7f15f2a13",
                     bytes: 5_627_044_256, minMemoryGB: 16),
        BuiltInModel(id: "gemma-4-12b", name: "Gemma 4 12B", repo: "lmstudio-community/gemma-4-12B-it-GGUF",
                     file: "gemma-4-12B-it-Q4_K_M.gguf",
                     sha256: "95d83ba36642b1f385fb906b5962a71763361be3bac930a709945f72d97473f8",
                     bytes: 7_381_382_944, minMemoryGB: 32),
        // Notes eval, 2026-12-07: 100 % owners like Qwen3.8 27B, 3.5× faster. Its n-gram
        // table (14 of 36 GB) stays on disk, so it holds ~22 GB in memory.
        BuiltInModel(id: "qwen4-35b-a3b", name: "Qwen4 35B-A3B", repo: "lmstudio-community/Qwen4-35B-A3B-GGUF",
                     file: "Qwen4-35B-A3B-Q4_K_M.gguf",
                     sha256: "f471cd0986419792f35f7f8459f710490375c91eec7960a3a72bbde8fd50b88b",
                     bytes: 36_078_191_840, minMemoryGB: 64,
                     serverFlags: ["--load-mode", "mmap", "--lazy-mode", "on", "-ot", "per_layer_token_embd=CPU"]),
    ]

    /// No longer offered, but still run for those who downloaded them, until
    /// their tier's current model is there too.
    package static let retired: [BuiltInModel] = [
        BuiltInModel(id: "qwen3.8-27b", name: "Qwen3.8 27B", repo: "lmstudio-community/Qwen3.8-27B-GGUF",
                     file: "Qwen3.8-27B-Q4_K_M.gguf",
                     sha256: "e00082f779fa385cee8c68a3ec8833a75778cc87272240b942f74e0b8243e520",
                     bytes: 16_810_714_336, minMemoryGB: 64),
    ]

    /// Every model Earl recognises on disk: the offered ones, then the retired.
    package static var known: [BuiltInModel] { all + retired }

    /// The tier for this much memory: the largest whose `minMemoryGB` it
    /// reaches; below the smallest tier, the smallest.
    package static func forMemory(_ bytes: UInt64) -> BuiltInModel {
        let gb = Int((Double(bytes) / 1_073_741_824).rounded())
        let tiers = all.sorted { $0.minMemoryGB < $1.minMemoryGB }
        return tiers.last { $0.minMemoryGB <= gb } ?? tiers[0]
    }

    /// The one to run among those on disk: this Mac's tier, else the largest
    /// that suits its memory. nil when none suits it (a larger tier's file
    /// would swap), so the right-size download is offered instead.
    package static func best(of downloaded: [BuiltInModel], memory: UInt64) -> BuiltInModel? {
        // Within a tier, the offered model before a retired one.
        downloaded.filter { fits($0, memory: memory) }.max { a, b in
            (a.minMemoryGB, a.isOffered ? 1 : 0) < (b.minMemoryGB, b.isOffered ? 1 : 0)
        }
    }

    /// This tier or a smaller one: a larger tier's model would make this Mac swap.
    package static func fits(_ model: BuiltInModel, memory: UInt64) -> Bool {
        model.minMemoryGB <= forMemory(memory).minMemoryGB
    }

    package static let needsMoreMemory = "This notes writer needs a Mac with more memory."

    /// "Use a File I Have…" with a built-in model's file: why it can't be added
    /// on this Mac, or nil when it can.
    package static func importRefusal(_ model: BuiltInModel, memory: UInt64) -> String? {
        fits(model, memory: memory) ? nil : needsMoreMemory
    }

    package static func matching(sha256: String) -> BuiltInModel? { known.first { $0.sha256 == sha256 } }

    package var isOffered: Bool { Self.all.contains(self) }

    package var displayName: String { name }
    /// Where the file lives: `llm/` in the models folder, beside the transcription models.
    package func path(in modelsDir: URL) -> URL { modelsDir.appendingPathComponent("llm/\(file)") }
    /// The model file for the built-in server; nil until it's all there
    /// (a file of another size is a leftover, not the model).
    package func fileURL(in modelsDir: URL) -> URL? { isComplete(fileSize: Self.size(of: path(in: modelsDir))) ? path(in: modelsDir) : nil }

    package func isComplete(fileSize: Int64?) -> Bool { fileSize == bytes }

    /// The most context the built-in server runs this model with: on Macs of
    /// 16 GB or less, 32k, so the cache leaves room for everything else (a
    /// longer meeting is read in parts). nil: the usual cap.
    package var contextCap: Int? { minMemoryGB <= 16 ? 32_768 : nil }

    package static func size(of url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
    }
}

package enum NotesBackend: Equatable {
    /// A server the user added; `model` is the one it serves, when it says.
    case custom(url: String, model: String? = nil)
    case lmStudio(model: String)
    case ollama(model: String)
    case builtIn(model: BuiltInModel)
    case none
}

extension NotesBackend {
    package var isBuiltIn: Bool { if case .builtIn = self { true } else { false } }
    package var isLMStudio: Bool { if case .lmStudio = self { true } else { false } }
    package var isCustom: Bool { if case .custom = self { true } else { false } }
}

/// A server the user added to the writer list (Settings → Notes).
package struct NotesServer: Codable, Equatable, Hashable, Identifiable, Sendable {
    package var id: String
    package var name: String
    /// The OpenAI-compatible base URL, …/v1.
    package var url: String

    package init(id: String = UUID().uuidString, name: String, url: String) {
        self.id = id
        self.name = name
        self.url = url
    }

    /// "localhost:8098" → "http://localhost:8098/v1": what people type, made a base URL.
    package static func baseURL(from typed: String) -> String? {
        var t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if !t.contains("://") { t = "http://" + t }
        while t.hasSuffix("/") { t.removeLast() }
        guard let c = URLComponents(string: t), let scheme = c.scheme, ["http", "https"].contains(scheme),
              let host = c.host, !host.isEmpty else { return nil }
        if c.path.isEmpty { t += "/v1" }
        return t
    }
}

/// Which writer the user picked. Anything but `.automatic` is final: when it
/// is off, notes fail with a clear message rather than go somewhere else.
package enum NotesWriter: Equatable, Hashable, Sendable {
    case automatic, lmStudio, ollama, builtIn
    case server(id: String)

    package init(rawValue: String) {
        switch rawValue {
        case "lmStudio": self = .lmStudio
        case "ollama": self = .ollama
        case "builtIn": self = .builtIn
        default:
            if rawValue.hasPrefix("server:") { self = .server(id: String(rawValue.dropFirst(7))) }
            else { self = .automatic }
        }
    }

    package var rawValue: String {
        switch self {
        case .automatic: "automatic"
        case .lmStudio: "lmStudio"
        case .ollama: "ollama"
        case .builtIn: "builtIn"
        case .server(let id): "server:\(id)"
        }
    }
}

package struct FoundServers: Equatable {
    /// The writer picked in Settings.
    package var writer: NotesWriter = .automatic
    /// The servers the user added, and the models each lists (nil: not reachable).
    package var servers: [NotesServer] = []
    package var serverModels: [String: [String]] = [:]
    package var lmStudioModels: [LMStudioModel]?
    package var lmStudioInstalled: Bool
    package var ollamaModels: [OllamaModel]?
    package var builtInDownloaded: [BuiltInModel]
    /// The notes model was chosen in Settings (not just the default).
    package var llmModelStored: Bool = false

    package init(writer: NotesWriter = .automatic, servers: [NotesServer] = [], serverModels: [String: [String]] = [:],
                 lmStudioModels: [LMStudioModel]? = nil, lmStudioInstalled: Bool, ollamaModels: [OllamaModel]? = nil,
                 builtInDownloaded: [BuiltInModel], llmModelStored: Bool = false) {
        self.writer = writer
        self.servers = servers
        self.serverModels = serverModels
        self.lmStudioModels = lmStudioModels
        self.lmStudioInstalled = lmStudioInstalled
        self.ollamaModels = ollamaModels
        self.builtInDownloaded = builtInDownloaded
        self.llmModelStored = llmModelStored
    }
}

/// Which engine writes the notes: the user's own server, a colleague's
/// LM Studio or Ollama models, else the built-in one.
package enum NotesEngine {
    /// LM Studio's address and model when nothing else is set (Prefs' defaults).
    package static let defaultLMStudioURL = "http://localhost:1234/v1"
    package static let defaultLMStudioModel = "google/gemma-4-e4b"
    package static let lmStudioURL = "http://localhost:1234"
    package static let ollamaURL = "http://localhost:11434"

    package static func choose(_ f: FoundServers, memory: UInt64, preferredModel: String?) -> NotesBackend {
        switch f.writer {
        case .automatic: break
        case .lmStudio:
            // Picked: LM Studio it is, started by Earl when it's off.
            if let pick = lmStudioChoice(f.lmStudioModels ?? [], memory: memory, preferred: preferredModel) {
                return .lmStudio(model: pick)
            }
            return .lmStudio(model: f.llmModelStored ? preferredModel ?? defaultLMStudioModel : defaultLMStudioModel)
        case .ollama:
            let all = f.ollamaModels ?? []
            let preferred = preferredModel.map { OllamaContext.base(of: $0, among: all) }
            return .ollama(model: ollamaChoice(all, memory: memory, preferred: preferred) ?? "")
        case .builtIn:
            return BuiltInModel.best(of: f.builtInDownloaded, memory: memory).map { .builtIn(model: $0) } ?? .none
        case .server(let id):
            if let server = f.servers.first(where: { $0.id == id }) {
                let models = f.serverModels[id] ?? []
                let model = preferredModel.flatMap { models.contains($0) ? $0 : nil } ?? models.first
                return .custom(url: server.url, model: model)
            }
            // A server that was removed: back to Earl's choice.
        }
        let ollama = ollamaChoice(f.ollamaModels ?? [], memory: memory,
                                  preferred: preferredModel.map { OllamaContext.base(of: $0, among: f.ollamaModels ?? []) })

        if let models = f.lmStudioModels {
            if let pick = lmStudioChoice(models, memory: memory, preferred: preferredModel) { return .lmStudio(model: pick) }
        } else if f.lmStudioInstalled, !pickedOllamaModel(preferredModel, f.ollamaModels ?? []),
                  f.llmModelStored || ollama == nil {
            // LM Studio is off: Earl starts it, unless Ollama runs with models
            // and nothing in Settings asks for an LM Studio model. A model picked
            // in Settings that Ollama runs is an Ollama choice.
            return .lmStudio(model: preferredModel ?? defaultLMStudioModel)
        }

        if let ollama { return .ollama(model: ollama) }
        if let built = BuiltInModel.best(of: f.builtInDownloaded, memory: memory) { return .builtIn(model: built) }
        return .none
    }

    /// The preferred model if LM Studio has it, else the recommended one, else
    /// the smallest (no parsable size, or none fits: still use what they have
    /// rather than offer a download). nil when it has no LLM.
    private static func lmStudioChoice(_ models: [LMStudioModel], memory: UInt64, preferred: String?) -> String? {
        let llms = models.filter(\.isLLM)
        if let preferred, llms.contains(where: { $0.key == preferred }) { return preferred }
        if let best = ModelAdvice.recommended(models, memory: memory) { return best }
        return llms.min(by: { ($0.size_bytes ?? .max, $0.key) < ($1.size_bytes ?? .max, $1.key) })?.key
    }

    /// The preferred model if present, else the largest whose weights fit in
    /// 45 % of memory (ties: first name alphabetically), else the smallest.
    /// Embedding models never write notes, and Earl's own larger-context
    /// copies (OllamaContext) are never chosen: Earl makes them from the base.
    private static func ollamaChoice(_ all: [OllamaModel], memory: UInt64, preferred: String?) -> String? {
        let models = usableOllamaModels(all)
        if let preferred, models.contains(where: { $0.name == preferred }) { return preferred }
        let fitting = models
            .filter { Double($0.size) <= Double(memory) * 0.45 }
            .sorted { ($0.size, $1.name) > ($1.size, $0.name) }
        if let best = fitting.first { return best.name }
        return models.min { ($0.size, $0.name) < ($1.size, $1.name) }?.name
    }

    /// Ollama's models Earl may write notes with: no embedding models, no Earl copies.
    private static func usableOllamaModels(_ all: [OllamaModel]) -> [OllamaModel] {
        all.filter { !$0.name.lowercased().contains("embed") && !OllamaContext.isDerived($0.name) }
    }

    /// Whether the model picked in Settings (a copy maps back to its base) is one Ollama runs.
    private static func pickedOllamaModel(_ preferred: String?, _ all: [OllamaModel]) -> Bool {
        guard let preferred else { return false }
        let base = OllamaContext.base(of: preferred, among: all)
        return usableOllamaModels(all).contains { $0.name == base }
    }

    // MARK: Applying the choice

    /// The server URL a user typed in the old single field: the stored one
    /// when it isn't empty or the default. Read once, to add it to the list.
    package static func userURL(stored: String?) -> String? {
        guard let stored, !stored.isEmpty, stored != defaultLMStudioURL else { return nil }
        return stored
    }

    /// The OpenAI-compatible base URL (…/v1). nil for the built-in engine,
    /// whose server picks its port when it starts (BuiltInServer.ensure), and
    /// when nothing writes notes.
    package static func baseURL(for backend: NotesBackend) -> String? {
        switch backend {
        case .custom(let url, _): url
        case .lmStudio: lmStudioURL + "/v1"
        case .ollama: ollamaURL + "/v1"
        case .builtIn, .none: nil
        }
    }

    /// The model to ask for; `fallback` (the setting) when the backend doesn't name one.
    package static func model(for backend: NotesBackend, fallback: String) -> String {
        switch backend {
        case .lmStudio(let m), .ollama(let m): m
        case .builtIn(let m): m.id
        case .custom(_, let m): m ?? fallback
        case .none: fallback
        }
    }

    /// The Summaries card's first line: "Using LM Studio · gemma-4-e4b".
    package static func label(_ backend: NotesBackend) -> String {
        switch backend {
        case .lmStudio(let m): "Using LM Studio · \(m.split(separator: "/").last.map(String.init) ?? m)"
        case .ollama(let m): m.isEmpty ? "Using Ollama" : "Using Ollama · \(m)"
        case .builtIn(let m): "Built in · \(m.displayName)"
        case .custom(let url, _): "Using \(hostAndPort(url))"
        case .none: "Nothing writes notes yet"
        }
    }

    /// "localhost:8098" for "http://localhost:8098/v1".
    package static func hostAndPort(_ url: String) -> String {
        URLComponents(string: url).flatMap { c in c.host.map { h in c.port.map { "\(h):\($0)" } ?? h } } ?? url
    }

    package static let noWriter = "No notes writer is set up yet. Finish getting ready, or turn notes off."

    /// The job's first status line.
    package static func connecting(_ backend: NotesBackend) -> String {
        switch backend {
        case .lmStudio: "Connecting to LM Studio…"
        case .ollama: "Connecting to Ollama…"
        case .builtIn: "Starting the note writer…"
        case .custom, .none: "Connecting to the notes server…"
        }
    }

    /// For diagnostics.
    package static func kind(_ backend: NotesBackend) -> String {
        switch backend {
        case .lmStudio: "LM Studio"
        case .ollama: "Ollama"
        case .builtIn: "Built in"
        case .custom: "Custom server"
        case .none: "None"
        }
    }

    // MARK: Discovery

    package static func isLocal(_ url: String) -> Bool {
        guard let host = URLComponents(string: url)?.host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1"].contains(host)
    }

    /// `GET /api/tags`: nil when Ollama isn't running.
    package static func ollamaTags(_ base: String) async -> [OllamaModel]? {
        guard isLocal(base), let url = URL(string: base + "/api/tags") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 1)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return ollamaModels(from: data)
    }

    /// `GET …/v1/models` on a server the user added: the ids it serves, nil when it doesn't answer.
    package static func serverModels(_ baseURL: String, timeout: TimeInterval = 1.5) async -> [String]? {
        struct List: Decodable { struct M: Decodable { let id: String }; let data: [M] }
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/models") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONDecoder().decode(List.self, from: data) else { return nil }
        return list.data.map(\.id).filter { !$0.contains("embed") && !OllamaContext.isDerived($0) }
    }

    package static func ollamaModels(from data: Data) -> [OllamaModel]? {
        struct Tags: Decodable { let models: [OllamaModel] }
        return try? JSONDecoder().decode(Tags.self, from: data).models
    }
}

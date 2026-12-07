import EarlCore
import EarlAudio
import EarlStages
import EarlWhisper
import EarlFluid
import EarlLLM
import SwiftUI

// R2-7: reliable, better meeting notes. The prompt, the check that an answer
// is usable, the notes language and model settings, and speed from real runs.

// MARK: - Tidying a listening kind's notes (K-1)

enum NotesTidy {
    /// "Reach out if you have questions" isn't a to-do. qwen3.8-27b kept one
    /// in "For you" on a real demo even with the rule in the template.
    static let invitations = ["if you have questions", "if you have any questions", "any questions", "reach out",
                              "feel free", "if needed", "bei bedarf", "bei fragen", "bei weiteren fragen",
                              "falls fragen", "wenn fragen", "melden, falls", "jederzeit"]

    static func isInvitation(_ task: String) -> Bool {
        let t = task.lowercased()
        return invitations.contains { t.contains($0) }
    }

    /// Drops invitation to-dos under "For you", and the heading when nothing's left.
    static func withoutInvitations(_ markdown: String) -> String {
        var lines = markdown.components(separatedBy: "\n")
        var inForYou = false
        var heading: Int?
        var kept = 0
        var drop = IndexSet()
        for (i, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                if let heading, inForYou, kept == 0 { drop.insert(heading) }
                inForYou = FrontPageNotes.kind(of: trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)) == .actions
                    && trimmed.lowercased().contains("for you")
                heading = inForYou ? i : nil
                kept = 0
                continue
            }
            guard inForYou, !trimmed.isEmpty else { continue }
            if let item = ActionItems.parseLine(line, meetingID: "", index: i), isInvitation(item.text) {
                drop.insert(i)
            } else {
                kept += 1
            }
        }
        if let heading, inForYou, kept == 0 { drop.insert(heading) }
        for i in drop.reversed() { lines.remove(at: i) }
        return lines.joined(separator: "\n").replacingOccurrences(of: "\n\n\n\n", with: "\n\n")
            .replacingOccurrences(of: "\n\n\n", with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Prefs.Key {
    static let notesLanguage = "notesLanguage"
    static let nameModel = "nameGuessModel"
    static let modelSpeeds = "llmModelSpeeds"
    static let thinkingModels = "llmThinkingModels"
}

extension Prefs {
    static var notesLanguage: String {
        Prefs.defaults.string(forKey: Key.notesLanguage) ?? NotesLanguage.automatic
    }
    /// The model for name guessing; empty means the notes model.
    static var nameModel: String {
        let id = Prefs.defaults.string(forKey: Key.nameModel) ?? ""
        // "Same as notes": the model Earl writes notes with (D-3: Ollama's, or the one it chose).
        return id.isEmpty ? NotesEngine.model(for: NotesEngine.current, fallback: llmModel) : id
    }
    /// Models allowed to think before writing notes. Off by default: on a
    /// 30-minute synthetic meeting, Bonsai 27B took 292 s thinking and 83 s
    /// not, with the same owners; Qwen 3.8 27B took 112 s without thinking
    /// and 9 minutes with it on a real meeting (NotesEvalTests).
    static func notesThinking(_ model: String) -> Bool {
        // D-3: the built-in note writers never think (`reasoning_effort: "none"`); that's how they were chosen.
        if BuiltInModel.known.contains(where: { $0.id == model }) { return false }
        return (Prefs.defaults.stringArray(forKey: Key.thinkingModels) ?? []).contains(model)
    }
    static func setNotesThinking(_ on: Bool, for model: String) {
        var list = Set(Prefs.defaults.stringArray(forKey: Key.thinkingModels) ?? [])
        if on { list.insert(model) } else { list.remove(model) }
        Prefs.defaults.set(list.sorted(), forKey: Key.thinkingModels)
    }
}

// MARK: - Speed from real runs

/// Tokens per second and the time per 30 minutes of meeting, from the last
/// real summary with each model, for an honest estimate in Settings.
struct ModelSpeed: Equatable {
    var tokensPerSecond: Double
    var secondsPer30Minutes: Double

    static func all() -> [String: ModelSpeed] {
        let raw = Prefs.defaults.dictionary(forKey: Prefs.Key.modelSpeeds) as? [String: [Double]] ?? [:]
        return raw.compactMapValues { $0.count == 2 ? ModelSpeed(tokensPerSecond: $0[0], secondsPer30Minutes: $0[1]) : nil }
    }

    static func record(model: String, tokensPerSecond: Double?, seconds: Double, meetingSeconds: Double) {
        // Very short meetings say little about longer ones; the fixed cost dominates.
        guard meetingSeconds >= 120 else { return }
        var raw = Prefs.defaults.dictionary(forKey: Prefs.Key.modelSpeeds) as? [String: [Double]] ?? [:]
        raw[model] = [tokensPerSecond ?? 0, seconds * 1800 / meetingSeconds]
        Prefs.defaults.set(raw, forKey: Prefs.Key.modelSpeeds)
    }

    var text: String {
        let per = "About \(Format.duration(secondsPer30Minutes)) per 30-minute meeting"
        return tokensPerSecond > 0 ? "\(per) · \(Int(tokensPerSecond)) tok/s" : per
    }
}

// MARK: - Settings

/// The models in the Summaries card, with sizes, the recommendation and speed.
struct NotesModelList: View {
    let models: [LLMModel]
    /// D-3: the model in use (Ollama's or the recommended one can differ from the setting).
    var active: String?
    @AppStorage(Prefs.Key.llmModel, store: Prefs.defaults) private var llmModel = Prefs.defaultLLMModel
    @AppStorage(Prefs.Key.llmURL, store: Prefs.defaults) private var llmURL = Prefs.defaultLLMURL
    @State private var details: [String: LMStudioModel] = [:]
    @State private var recommended: String?

    var body: some View {
        let speeds = ModelSpeed.all()
        VStack(spacing: 2) {
            ForEach(models) { row($0, speed: speeds[$0.id]) }
        }
        .task(id: models.map(\.id).joined() + models.map { $0.state ?? "" }.joined()) {
            let list = await LMStudioModels.list(baseURL: llmURL) ?? []
            details = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            recommended = ModelAdvice.recommended(list)
        }
    }

    private func row(_ model: LLMModel, speed: ModelSpeed?) -> some View {
        let selected = (active ?? llmModel) == model.id
        let info = details[model.id]
        let size = info.map(ModelAdvice.sizeText) ?? model.quantization
        let context = (info?.loadedContext ?? model.loadedContextLength).map { "loaded with \($0 / 1024)k context" }
        return ListRow(selected: selected) {
            RadioMark(selected: selected)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.id).font(.settingsRowTitle)
                    if recommended == model.id {
                        Text("Recommended for notes")
                            .font(.paperLabel)
                            .foregroundStyle(Paper.ok)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Paper.ok.opacity(0.12), in: Capsule())
                    }
                }
                Text([size, model.isLoaded ? context ?? "loaded" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.settingsNote)
                    .foregroundStyle(Paper.inkMuted)
                Text(speed?.text ?? "Speed untested")
                    .font(.settingsNote)
                    .foregroundStyle(Paper.inkMuted)
            }
            Spacer()
        }
        .onTapGesture { llmModel = model.id }
    }
}

/// Notes language and the model for name guessing, under the model list.
struct NotesOptions: View {
    let models: [LLMModel]
    /// D-3: the model in use; the setting when nil.
    var active: String?
    @AppStorage(Prefs.Key.notesLanguage, store: Prefs.defaults) private var notesLanguage = NotesLanguage.automatic
    @AppStorage(Prefs.Key.nameModel, store: Prefs.defaults) private var nameModel = ""
    @AppStorage(Prefs.Key.llmModel, store: Prefs.defaults) private var llmModel = Prefs.defaultLLMModel
    @AppStorage(Prefs.Key.llmURL, store: Prefs.defaults) private var llmURL = Prefs.defaultLLMURL
    @State private var thinking = false
    private var model: String { active ?? llmModel }
    @State private var canThink = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if canThink {
                Toggle("Let \(model.split(separator: "/").last.map(String.init) ?? model) think before writing notes",
                       isOn: $thinking)
                    .font(.settingsRow)
                    .onChange(of: thinking) { _, on in Prefs.setNotesThinking(on, for: model) }
                Text("Thinking takes several times longer and rarely changes who does what.")
                    .font(.settingsNote)
                    .foregroundStyle(Paper.inkMuted)
            }
            HStack {
                Text("Notes language").font(.settingsRow)
                Spacer()
                Picker("Notes language", selection: $notesLanguage) {
                    ForEach(NotesLanguage.options, id: \.code) { Text($0.name).tag($0.code) }
                }
                .labelsHidden()
                .fixedSize()
            }
            HStack {
                Text("Model for name guessing").font(.settingsRow)
                Spacer()
                Picker("Model for name guessing", selection: $nameModel) {
                    Text("Same as notes").tag("")
                    ForEach(models) { Text($0.id).tag($0.id) }
                    // Keep a model that isn't listed right now selectable.
                    if !nameModel.isEmpty && !models.contains(where: { $0.id == nameModel }) {
                        Text(nameModel).tag(nameModel)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text("Name guessing is a short task, so a small, fast model is usually enough.")
                .font(.settingsNote)
                .foregroundStyle(Paper.inkMuted)
        }
        .task(id: model) {
            thinking = Prefs.notesThinking(model)
            canThink = await LMStudioModels.model(baseURL: llmURL, id: model)?.reasons ?? false
        }
    }
}

/// The Details tab line about the model's context, e.g. "Loaded with 32k context by Earl".
enum NotesContextText {
    static func text(_ info: MeetingInfo) -> String? {
        guard let context = info.summaryContext else { return nil }
        return "Loaded with \(context / 1024)k context" + (info.summaryContextByEarl == true ? " by Earl" : "")
    }
}

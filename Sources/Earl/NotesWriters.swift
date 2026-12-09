import EarlLLM
import SwiftUI

/// Settings → Notes: who writes the notes. Automatic lets Earl choose; any
/// other row is final, so a writer that's off makes notes fail with a clear
/// message instead of going somewhere else. Each row says whether it runs.
struct NotesWriterList: View {
    @EnvironmentObject private var engine: Engine
    @AppStorage(Prefs.Key.notesWriter, store: Prefs.defaults) private var writerRaw = NotesWriter.automatic.rawValue
    @AppStorage(Prefs.Key.notesServers, store: Prefs.defaults) private var serversJSON = "[]"
    @State private var adding = false
    @State private var name = ""
    @State private var address = ""
    @State private var hovered: String?

    var body: some View {
        let picked = NotesWriter(rawValue: writerRaw)
        VStack(spacing: 0) {
            row(id: "automatic", "Automatic", status: automaticStatus, selected: picked == .automatic) { pick(.automatic) }
            row(id: "lmStudio", "LM Studio", status: lmStudioStatus, selected: picked == .lmStudio) { pick(.lmStudio) }
            row(id: "ollama", "Ollama", status: ollamaStatus, selected: picked == .ollama) { pick(.ollama) }
            row(id: "builtIn", "Built in", status: builtInStatus, selected: picked == .builtIn) { pick(.builtIn) }
            ForEach(Prefs.decodeServers(serversJSON)) { server in
                row(id: server.id, server.name, detail: NotesEngine.hostAndPort(server.url),
                    status: serverStatus(server), selected: picked == .server(id: server.id),
                    remove: { Task { await engine.removeServer(server.id) } }) { pick(.server(id: server.id)) }
            }
            if adding { addForm } else { addRow }
        }
        .background(Paper.paperSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .frame(maxWidth: 560, alignment: .leading)
    }

    private func pick(_ writer: NotesWriter) {
        Task { await engine.pick(writer) }
    }

    // MARK: Rows

    private func row(id: String, _ title: String, detail: String? = nil, status: (StatusLabel.Kind, String),
                     selected: Bool, remove: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Paper.ink)
                .opacity(selected ? 1 : 0)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 15, weight: selected ? .semibold : .regular))
                .foregroundStyle(Paper.ink)
                .lineLimit(1)
            if let detail {
                Text(detail).font(.system(size: 13).monospacedDigit()).foregroundStyle(Paper.inkMuted).lineLimit(1)
            }
            Spacer(minLength: 12)
            StatusLabel(kind: status.0, text: status.1).lineLimit(1)
            // The same slot on every row, so the statuses line up.
            ZStack {
                Color.clear
                if let remove {
                    Button(action: remove) { Image(systemName: "trash") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Paper.inkMuted)
                        .help("Remove \(title)")
                        .opacity(hovered == id ? 1 : 0)
                }
            }
            .frame(width: 16, height: 16)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .overlay(alignment: .bottom) { Rectangle().fill(Paper.hairline).frame(height: 1).padding(.leading, 38) }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(SettingsMotion.quick) { action() } }
        .onHover { hovered = $0 ? id : (hovered == id ? nil : hovered) }
        .pointerStyle(.link)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).frame(width: 16)
            Text("Add a server…").font(.system(size: 15))
            Spacer()
        }
        .foregroundStyle(Paper.inkMuted)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(SettingsMotion.quick) { adding = true } }
        .pointerStyle(.link)
        .accessibilityAddTraits(.isButton)
    }

    private var addForm: some View {
        let url = NotesServer.baseURL(from: address)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("Name", text: $name).frame(width: 150)
                TextField("Address, e.g. localhost:8080", text: $address)
                    .onSubmit { add(url) }
            }
            .textFieldStyle(.roundedBorder)
            HStack(spacing: 10) {
                Button("Add") { add(url) }
                    .buttonStyle(.paperSecondary)
                    .disabled(url == nil)
                Button("Cancel") { reset() }.buttonStyle(.plain).foregroundStyle(Paper.inkMuted)
                Text("Any OpenAI-compatible server.").font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
            }
        }
        .controlSize(.large)
        .padding(12)
    }

    private func add(_ url: String?) {
        guard let url else { return }
        let title = name.trimmingCharacters(in: .whitespaces)
        let server = NotesServer(name: title.isEmpty ? NotesEngine.hostAndPort(url) : title, url: url)
        reset()
        Task { await engine.addServer(server) }
    }

    private func reset() {
        withAnimation(SettingsMotion.quick) { adding = false }
        name = ""
        address = ""
    }

    // MARK: Status

    private var automaticStatus: (StatusLabel.Kind, String) {
        guard var f = engine.found else { return (.idle, "Looking…") }
        f.writer = .automatic
        let choice = NotesEngine.choose(f, memory: ProcessInfo.processInfo.physicalMemory, preferredModel: Prefs.llmModel)
        switch choice {
        case .none: return (.attention, "Nothing found")
        case .lmStudio: return (.ok, "Now LM Studio")
        case .ollama: return (.ok, "Now Ollama")
        case .builtIn: return (.ok, "Now built in")
        case .custom(let url, _): return (.ok, "Now \(NotesEngine.hostAndPort(url))")
        }
    }

    private var lmStudioStatus: (StatusLabel.Kind, String) {
        guard let f = engine.found else { return (.idle, "…") }
        if f.lmStudioModels != nil { return (.ok, "Running") }
        return f.lmStudioInstalled ? (.idle, "Starts when needed") : (.idle, "Not installed")
    }

    private var ollamaStatus: (StatusLabel.Kind, String) {
        guard let f = engine.found else { return (.idle, "…") }
        guard let models = f.ollamaModels else { return (.idle, "Off") }
        return models.isEmpty ? (.attention, "No models") : (.ok, "Running")
    }

    private var builtInStatus: (StatusLabel.Kind, String) {
        if engine.notesBackend.isBuiltIn, engine.server.reachable { return (.ok, "Running") }
        let memory = ProcessInfo.processInfo.physicalMemory
        let ready = BuiltInModel.best(of: BuiltInModel.downloaded, memory: memory) != nil
        return ready ? (.ok, "Starts when needed") : (.idle, "Not downloaded")
    }

    private func serverStatus(_ server: NotesServer) -> (StatusLabel.Kind, String) {
        guard let f = engine.found else { return (.idle, "…") }
        return f.serverModels[server.id] != nil ? (.ok, "Running") : (.attention, "Can't reach")
    }
}

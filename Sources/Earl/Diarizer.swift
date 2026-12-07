import EarlCore
import EarlAudio
import EarlStages
import EarlWhisper
import EarlFluid
import EarlLLM
import EarlFluid
import EarlLLM
import SwiftUI

// R2-2: the speaker separation setting and download state; pyannote itself
// is in EarlFluid (PyannoteSeparator).

extension Prefs.Key {
    static let separateSpeakers = "separateSpeakers"
    static let separateMicSpeakers = "separateMicSpeakers"
}

extension Prefs {
    static var separateSpeakers: Bool { Prefs.defaults.object(forKey: Key.separateSpeakers) as? Bool ?? true }
    static var separateMicSpeakers: Bool {
        Prefs.defaults.object(forKey: Key.separateMicSpeakers) as? Bool ?? false
    }
    /// FluidAudio keeps its repo in a folder of its own under this one.
    static let speakerModelsDir = modelsDir.appendingPathComponent("speakers", isDirectory: true)
}

/// The app's speaker separator: pyannote in Earl's models folder.
typealias Diarizer = PyannoteSeparator

extension PyannoteSeparator {
    init() { self.init(modelsDir: Prefs.speakerModelsDir) }
}

/// Download state of the speaker model, shared by Settings and processing.
@MainActor
final class SpeakerModel: ObservableObject {
    static let shared = SpeakerModel()

    @Published private(set) var installedBytes: Int64?
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?

    private var task: Task<Void, Never>?

    init() { refresh() }

    func refresh() {
        let diarizer = Diarizer()
        installedBytes = diarizer.isInstalled ? diarizer.installedBytes : nil
    }

    func download() {
        guard task == nil else { return }
        error = nil
        progress = 0
        task = Task {
            do {
                try await Diarizer().download { p in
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

    func cancel() {
        task?.cancel()
    }

    func delete() {
        try? FileManager.default.trashItem(at: Diarizer().repoDir, resultingItemURL: nil)
        refresh()
    }
}

/// The Speakers card under the hood.
struct SpeakerSettings: View {
    @AppStorage(Prefs.Key.separateSpeakers, store: Prefs.defaults) private var separate = true
    @AppStorage(Prefs.Key.separateMicSpeakers, store: Prefs.defaults) private var separateMic = false
    @ObservedObject private var model = SpeakerModel.shared

    var body: some View {
        Card(title: "Speakers",
             subtitle: "Earl tells the voices on the call apart, so the transcript says who said what instead of one big Them.") {
            Toggle("Tell voices apart", isOn: $separate)
            if separate {
                Toggle("Also separate voices on my microphone (people in the room with you)", isOn: $separateMic)
                GuessNamesToggle() // R2-3
                SettingsRule()
                modelRow
                LiveSpeakerModelRow() // R2-5
                if let error = model.error {
                    StatusLabel(kind: .attention, text: error).font(.settingsNote)
                }
            }
            // R3-3: outside the switch above, so stored voices can always be deleted.
            SettingsRule()
            VoiceSettings()
        }
        .onAppear { model.refresh() }
    }

    private var modelRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Diarizer.modelName).font(.settingsRowTitle)
                Text(Diarizer.modelDetail).font(.settingsNote).foregroundStyle(Paper.inkMuted)
                Text(RecordingView.tilde(Diarizer().repoDir)).font(.settingsNote).foregroundStyle(Paper.inkMuted)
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
                .help("Move the speaker model to the Trash")
            } else {
                Button("Download \(Diarizer.approxSize)") { model.download() }
                    .buttonStyle(.paperSecondary)
                    .controlSize(.small)
            }
        }
    }
}

import EarlCore
import EarlFluid
import EarlStages
import SwiftUI

// L-1: the live transcript. Opt-in; Nemotron streaming writes what's said
// into the live speaker turns while recording. It is a caption only: the
// transcript is still written after the call (measured: the live text finds
// 72–92 % of the after-call words, docs/benchmarks.md).

extension Prefs.Key {
    static let liveTranscript = "liveTranscript"
}

extension NemotronStream.Model {
    /// The model in `modelsDir/live-transcript`, language found on its own
    /// (forcing German failed the gate on English calls).
    init(modelsDir: URL) {
        self.init(location: modelsDir.appendingPathComponent("live-transcript", isDirectory: true))
    }
}

extension Engines {
    /// The live transcript's model when the setting is on and it's downloaded;
    /// nil means record without live text. The live stage loads it.
    func liveTranscriptModel() -> NemotronStream.Model? {
        guard defaults.bool(forKey: Prefs.Key.liveTranscript) else { return nil }
        let model = NemotronStream.Model(modelsDir: modelsDir)
        return model.isInstalled ? model : nil
    }
}

/// The "Live transcript" switch and its model, in the Speakers card.
struct LiveTranscriptSettings: View {
    @AppStorage(Prefs.Key.liveTranscript, store: Prefs.defaults) private var on = false
    @ObservedObject private var downloads = ModelDownloads.shared
    private let model = NemotronStream.Model(modelsDir: Prefs.modelsDir)
    private var installed: Bool { downloads.installed[model.id] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Without its model the switch shows off (and can't be turned on),
            // even if it was on before the model was deleted.
            Toggle("Live transcript", isOn: Binding(get: { on && installed }, set: { on = $0 }))
                .disabled(!installed)
            Text("Shows what's said during the call, on the Neural Engine. Not saved; the transcript is written after the call.")
                .font(.settingsNote).foregroundStyle(Paper.inkMuted)
            ModelRow(slot: downloads.slot(model), title: NemotronStream.Model.displayName,
                     detail: "Speech to text while recording; finds the language on its own", size: NemotronStream.Model.approxSize,
                     trashHelp: "Move the live transcript model to the Trash") {
                // Downloading it is asking for it: switch it on.
                downloads.download(model) { error in if error == nil, model.isInstalled { on = true } }
            }
        }
    }
}

/// One downloadable model in Settings: name, detail and folder; then progress
/// with Cancel, size with Trash, or a Download button.
struct ModelRow: View {
    let slot: ModelSlot
    let title: String
    let detail: String
    let size: String
    let trashHelp: String
    var download: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.settingsRowTitle)
                    Text(detail).font(.settingsNote).foregroundStyle(Paper.inkMuted)
                    Text(RecordingView.tilde(slot.model.location)).font(.settingsNote).foregroundStyle(Paper.inkMuted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if let progress = slot.progress {
                    ProgressView(value: progress).frame(width: 80)
                    Text("\(Int(progress * 100))%").font(.settingsNote.monospacedDigit()).foregroundStyle(Paper.inkMuted)
                    Button {
                        slot.cancel()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.borderless)
                    .help("Cancel download")
                } else if let bytes = slot.installedBytes {
                    StatusLabel(kind: .ok, text: "Downloaded").font(.settingsNote)
                    Text(Format.bytes(bytes)).font(.settingsNote.monospacedDigit()).foregroundStyle(Paper.inkMuted)
                    Button {
                        slot.delete()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Paper.inkMuted)
                    .help(trashHelp)
                } else {
                    Button("Download \(size)") { (download ?? slot.download)() }
                        .buttonStyle(.paperSecondary)
                        .controlSize(.small)
                }
            }
            if let error = slot.error {
                StatusLabel(kind: .attention, text: error).font(.settingsNote)
            }
        }
        .onAppear { slot.refresh() }
    }
}

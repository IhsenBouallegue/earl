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

/// L-1: what Earl shows while you record, as one row per capability with its
/// control on the right. A model's name and size sit quietly under its row;
/// Trash appears when you reach for it.
struct WhileRecordingSettings: View {
    @AppStorage(Prefs.Key.liveTranscript, store: Prefs.defaults) private var captions = false
    @AppStorage(Prefs.Key.separateSpeakers, store: Prefs.defaults) private var separate = true
    @ObservedObject private var downloads = ModelDownloads.shared
    private let captionModel = NemotronStream.Model(modelsDir: Prefs.modelsDir)

    var body: some View {
        Card(title: "While you record",
             subtitle: "On this Mac's Neural Engine. Nothing live is saved; the transcript and notes come after the call.") {
            CapabilityRow(title: "Who's talking",
                          detail: separate ? "A face for each voice on the call."
                                           : "One face for the call while “Tell voices apart” is off, under Transcripts.",
                          slot: downloads.slot(FluidModel.liveSpeakers),
                          modelName: LiveSpeakerModel.name, size: LiveSpeakerModel.approxSize) {
                StatusLabel(kind: separate ? .ok : .idle, text: separate ? "On" : "Off").font(.settingsNote)
            }
            SettingsRule()
            CapabilityRow(title: "Live captions",
                          detail: "What people say, a second or two after they say it.",
                          slot: downloads.slot(captionModel),
                          modelName: NemotronStream.Model.displayName, size: NemotronStream.Model.approxSize,
                          download: {
                              // Downloading it is asking for it: switch it on.
                              downloads.download(captionModel) { error in if error == nil, captionModel.isInstalled { captions = true } }
                          }) {
                Toggle("Live captions", isOn: $captions)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)
            }
        }
    }
}

/// One thing Earl can do, backed by a downloadable model: title and a line on
/// the left; on the right a Download button, progress with Cancel, or
/// `control` once the model is here.
struct CapabilityRow<Control: View>: View {
    let title: String
    let detail: String
    let slot: ModelSlot
    let modelName: String
    let size: String
    var download: (() -> Void)?
    @ViewBuilder var control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.settingsRowTitle)
                    Text(detail).font(.settingsNote).foregroundStyle(Paper.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                trailing
            }
            ModelLine(slot: slot, name: modelName, size: size, download: download, showsDownload: false)
        }
        .onAppear { slot.refresh() }
    }

    @ViewBuilder
    private var trailing: some View {
        if slot.progress != nil {
            DownloadProgress(slot: slot)
        } else if slot.installedBytes != nil {
            control
        } else {
            Button("Download \(size)") { (download ?? slot.download)() }
                .buttonStyle(.paperSecondary)
                .controlSize(.small)
        }
    }
}

/// A model in one quiet line: "Name · 106 MB" with Trash on hover once it's
/// here; a Download button (or progress) when it isn't and `showsDownload`.
/// The folder is in the tooltip. Errors show under it.
struct ModelLine: View {
    let slot: ModelSlot
    let name: String
    let size: String
    var download: (() -> Void)?
    var showsDownload = true
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let bytes = slot.installedBytes, slot.progress == nil {
                HStack(spacing: 6) {
                    Text("\(name) · \(Format.bytes(bytes))")
                        .font(.settingsNote.monospacedDigit())
                        .foregroundStyle(Paper.inkMuted)
                    Button {
                        slot.delete()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Paper.inkMuted)
                    .help("Move \(name) to the Trash")
                    .accessibilityLabel("Move \(name) to the Trash")
                    .opacity(hovering ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: hovering)
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .help(RecordingView.tilde(slot.model.location))
            } else if showsDownload {
                HStack(spacing: 12) {
                    Text("\(name) isn't downloaded yet.").font(.settingsNote).foregroundStyle(Paper.inkMuted)
                    Spacer(minLength: 12)
                    if slot.progress != nil {
                        DownloadProgress(slot: slot)
                    } else {
                        Button("Download \(size)") { (download ?? slot.download)() }
                            .buttonStyle(.paperSecondary)
                            .controlSize(.small)
                    }
                }
            }
            if let error = slot.error {
                StatusLabel(kind: .attention, text: error).font(.settingsNote)
            }
        }
    }
}

/// A download under way: a bar, the percentage and Cancel.
struct DownloadProgress: View {
    let slot: ModelSlot

    var body: some View {
        HStack(spacing: 8) {
            ProgressView(value: slot.progress ?? 0).frame(width: 80)
            Text("\(Int((slot.progress ?? 0) * 100))%")
                .font(.settingsNote.monospacedDigit())
                .foregroundStyle(Paper.inkMuted)
                .frame(minWidth: 34, alignment: .trailing)
            Button {
                slot.cancel()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Cancel download")
            .accessibilityLabel("Cancel download")
        }
    }
}

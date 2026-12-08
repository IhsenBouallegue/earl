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

    /// Settings shows each live capability on its own; `.both` keeps the old card.
    enum Part { case both, speakers, captions }
    var part: Part = .both

    var body: some View {
        Card(title: "While you record",
             subtitle: "On this Mac's Neural Engine. Nothing live is saved; the transcript and notes come after the call.") {
            if part != .captions { speakersRows }
            if part != .speakers { captionsRows }
        }
    }

    @ViewBuilder
    private var speakersRows: some View {
        OptionRow(label: "Model") {
            SlotModelTile(slot: downloads.slot(FluidModel.liveSpeakers), name: LiveSpeakerModel.name,
                          note: "Neural Engine. On while Speakers is on.", size: LiveSpeakerModel.approxSize)
                .frame(width: 260)
        }
    }

    @ViewBuilder
    private var captionsRows: some View {
        OptionRow(label: "Model") {
            SlotModelTile(slot: downloads.slot(captionModel), name: NemotronStream.Model.displayName,
                          note: "Neural Engine. Nothing live is kept.", size: NemotronStream.Model.approxSize,
                          download: {
                              // Downloading it is asking for it: switch it on.
                              downloads.download(captionModel) { error in if error == nil, captionModel.isInstalled { captions = true } }
                          })
                .frame(width: 260)
        }
    }
}


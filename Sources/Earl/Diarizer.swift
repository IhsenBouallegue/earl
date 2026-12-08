import EarlCore
import EarlFluid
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

/// The Speakers card under the hood: telling voices apart after the call,
/// names, and voice memory. What shows while recording has its own card
/// (`WhileRecordingSettings`, L-1).
struct SpeakerSettings: View {
    @AppStorage(Prefs.Key.separateSpeakers, store: Prefs.defaults) private var separate = true
    @AppStorage(Prefs.Key.separateMicSpeakers, store: Prefs.defaults) private var separateMic = false
    @ObservedObject private var downloads = ModelDownloads.shared

    var body: some View {
        Card(title: "Speakers",
             subtitle: "Earl tells the voices on the call apart, so the transcript says who said what instead of one big Them.") {
            Toggle("Tell voices apart", isOn: $separate)
            if separate {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Also separate voices on my microphone (people in the room with you)", isOn: $separateMic)
                    GuessNamesToggle() // R2-3
                    ModelLine(slot: downloads.slot(FluidModel.speakers), name: "Speaker model", size: Diarizer.approxSize)
                        .help(Diarizer.modelDetail)
                }
                .padding(.leading, 20)
            }
            // R3-3: outside the switch above, so stored voices can always be deleted.
            SettingsRule()
            VoiceSettings()
        }
        .onAppear { downloads.slot(FluidModel.speakers).refresh() }
    }
}

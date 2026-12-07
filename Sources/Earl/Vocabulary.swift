import EarlCore
import EarlAudio
import EarlStages
import EarlWhisper
import EarlFluid
import EarlLLM
import SwiftUI

// R1-3: a custom vocabulary that biases Whisper (and the summary model)
// towards the right spellings of names, products and acronyms.
// Q-1: the prompt reads as a sentence (Whisper copies a bare list as speaker
// labels), and attendees are cleaned up before they reach it.

extension Prefs.Key {
    static let vocabulary = "vocabulary"
}

extension Prefs {
    /// The vocabulary as typed in Settings: one term per line (commas work too).
    static var vocabulary: String { Prefs.defaults.string(forKey: Key.vocabulary) ?? "" }
    static var vocabularyTerms: [String] { VocabularyPrompt.terms(from: vocabulary) }
}


/// The Vocabulary card under the hood.
struct VocabularySettings: View {
    @AppStorage(Prefs.Key.vocabulary, store: Prefs.defaults) private var vocabulary = ""

    var body: some View {
        let terms = VocabularyPrompt.terms(from: vocabulary)
        let fitting = VocabularyPrompt.fitting(terms).count

        Card(title: "Vocabulary",
             subtitle: "Earl gives these to Whisper so they're spelled right. Keep it to the words you actually hear in meetings.") {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $vocabulary)
                    .font(.settingsRow)
                    .scrollContentBackground(.hidden)
                    .frame(height: 120)
                if vocabulary.isEmpty {
                    // TextEditor has no placeholder; line this up with its text inset.
                    Text("One per line, for example:\nSkyfield\nKubernetes\nSarah Müller")
                        .font(.settingsRow)
                        .foregroundStyle(Paper.inkMuted)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .surface(padding: 8, radius: Theme.rowRadius)

            HStack {
                Text(countText(terms.count))
                    .foregroundStyle(Paper.inkMuted)
                Spacer()
                if fitting < terms.count {
                    StatusLabel(kind: .attention, text: "Only the first \(fitting) terms fit")
                }
            }
            .font(.settingsNote)
        }
    }

    private func countText(_ n: Int) -> String {
        switch n {
        case 0: return "No terms yet. Whisper is winging it."
        case 1: return "1 term"
        default: return "\(n) terms"
        }
    }
}

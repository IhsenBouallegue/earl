import EarlCore
import Foundation

// E-1: the stages of the offline pipeline, as interfaces. An engine is one
// adapter behind one of these (EarlWhisper, EarlFluid); the pipeline and the
// app never name it.

/// What the pipeline reports while it works.
package enum PipelineEvent {
    /// Started a track ("Them" or "Me"), index is 0-based.
    case track(speaker: String, index: Int, count: Int)
    case progress(Double)
    case language(String)
    case segment(Turn)
    /// Started telling the voices apart on a track (R2-2).
    case diarizing(speaker: String)
    /// Removing the call's echo from the mic track (R2-4).
    case removingEcho
}

/// Everything a recognizer needs besides the audio.
package struct RecognitionContext {
    /// The meeting folder, where a recognizer may leave its raw output.
    package var folder: URL
    /// A language code, or "auto".
    package var language: String
    /// The vocabulary as a sentence (R1-3, Q-1); nil means none.
    package var prompt: String?
    /// The vocabulary's words, for telling an echoed prompt from speech.
    package var promptWords: Set<String>
    package var log: URL

    package init(folder: URL, language: String, prompt: String?, promptWords: Set<String>, log: URL) {
        self.folder = folder
        self.language = language
        self.prompt = prompt
        self.promptWords = promptWords
        self.log = log
    }
}

/// One track, recognized. With word-level timing each phrase carries its
/// words; without, each phrase is a segment and `words` is empty.
package struct RecognizedTrack {
    package var phrases: [Phrase]
    package var language: String?
    /// Who spoke when, from an engine that tells voices apart itself
    /// (`RecognizerTraits.findsSpeakers`); nil otherwise.
    package var speakers: Diarization?

    package init(phrases: [Phrase], language: String?, speakers: Diarization? = nil) {
        self.phrases = phrases
        self.language = language
        self.speakers = speakers
    }
}

/// What a recognizer can do, for the pipeline and for Settings.
package struct RecognizerTraits {
    /// Uses the vocabulary prompt.
    package var takesVocabulary: Bool
    /// Finds the language on its own.
    package var findsLanguage: Bool
    /// Always gives word timings, so every track is read word by word.
    package var alwaysWordLevel: Bool
    /// "GPU", "Neural Engine", …
    package var runsOn: String
    /// Tells voices apart in the same pass and returns them in
    /// `RecognizedTrack.speakers`; the pipeline then skips the separator.
    package var findsSpeakers: Bool

    package init(takesVocabulary: Bool, findsLanguage: Bool, alwaysWordLevel: Bool, runsOn: String, findsSpeakers: Bool = false) {
        self.takesVocabulary = takesVocabulary
        self.findsLanguage = findsLanguage
        self.alwaysWordLevel = alwaysWordLevel
        self.runsOn = runsOn
        self.findsSpeakers = findsSpeakers
    }
}

/// Speech to text for one track at a time.
package protocol SpeechRecognizer: Sendable {
    var name: String { get }
    var traits: RecognizerTraits { get }
    /// Checked before anything runs; `notReadyMessage` says what to do.
    var isReady: Bool { get }
    var notReadyMessage: String { get }
    /// Called once per meeting, before the first track (loading a model).
    func prepare(log: URL) async throws
    /// `wordLevel` asks for word timings (speaker separation, the mic track).
    func recognize(_ audio: URL, track: String, speaker: String, wordLevel: Bool, context: RecognitionContext,
                   onEvent: @escaping @MainActor (PipelineEvent) -> Void) async throws -> RecognizedTrack
}

/// Tells the voices on one track apart.
package protocol SpeakerSeparator: Sendable {
    /// Stored as the meeting's speaker model.
    var name: String { get }
    var isReady: Bool { get }
    func separate(_ audio: URL) async throws -> Diarization
}

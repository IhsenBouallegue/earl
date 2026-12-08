import EarlCore
import EarlFluid
import EarlLLM
import EarlStages
import EarlWhisper
import Foundation

/// E-1: the one place that turns settings into engines. Processing, setup,
/// the menu bar and diagnostics ask it which transcriber runs and whether it
/// is ready; nothing else names Whisper or Parakeet.
struct Engines {
    var defaults: UserDefaults = Prefs.defaults
    var whisperPath = Prefs.whisperPath
    var whisperModel = Prefs.whisperModel
    var vadModel = Prefs.vadModel
    var parakeetModels = Prefs.parakeetModelsDir
    var modelsDir = Prefs.modelsDir

    /// Set to run another transcriber than the stored one (the reprocess tool).
    var chosen: TranscriptionEngine?

    /// The transcriber chosen under the hood; Whisper unless it's another known one.
    var choice: TranscriptionEngine {
        chosen ?? defaults.string(forKey: Prefs.Key.transcriptionEngine).flatMap(TranscriptionEngine.init) ?? .whisper
    }

    func recognizer() -> any SpeechRecognizer {
        switch choice {
        case .parakeetUltra: ParakeetRecognizer(modelsDir: parakeetModels)
        case .whisper: WhisperRecognizer(path: whisperPath, model: whisperModel, vadModel: vadModel)
        }
    }

    /// R2-2: pyannote, when telling voices apart is on.
    func separator() -> (any SpeakerSeparator)? { Prefs.separateSpeakers ? Diarizer() : nil }

    /// The pipeline for one meeting: its attendees join the vocabulary (R2-1,
    /// Q-1), and the echo gate runs unless the call was on headphones (R2-4).
    func pipeline(for info: MeetingInfo) -> Pipeline {
        var pipeline = Pipeline(recognizer: recognizer(), separator: separator(), language: Prefs.language)
        // Q-1: attendeeTerms drops mailing lists and "-Extern" suffixes,
        // and adds the company name; buildTerms is kept alongside the
        // prompt instead of re-parsed from its sentence.
        let attendeeTerms = VocabularyPrompt.attendeeTerms(info.attendees ?? [], vocabulary: Prefs.vocabularyTerms)
        pipeline.prompt = VocabularyPrompt.build(extraNames: attendeeTerms, vocabulary: Prefs.vocabularyTerms)
        pipeline.promptTerms = VocabularyPrompt.buildTerms(extraNames: attendeeTerms, vocabulary: Prefs.vocabularyTerms)
        pipeline.separateMic = Prefs.separateMicSpeakers
        pipeline.usedSpeakers = info.usedSpeakers
        return pipeline
    }

    func notesWriter() -> Summarizer { Summarizer() }
    func nameGuesser() -> SpeakerNameGuesser { SpeakerNameGuesser() }

    /// The model the job and the menu bar name: Parakeet Ultra, or Whisper's file.
    var transcriberName: String {
        choice == .parakeetUltra ? ParakeetEngine.modelName : WhisperModelOption.displayName(forPath: whisperModel)
    }

    /// Parakeet Ultra is chosen and downloaded, so Whisper's files aren't needed.
    var usesReadyParakeet: Bool { choice == .parakeetUltra && ParakeetEngine.isInstalled(in: parakeetModels) }

    /// What setup counts as present. The program and the model files are
    /// separate: a missing program is an install problem, missing files a
    /// download. A ready Parakeet needs none of Whisper's.
    static func setupFiles(usesReadyParakeet: Bool, whisperHelper: Bool, whisperModel: Bool, vad: Bool)
        -> (transcriberPresent: Bool, transcriberReady: Bool) {
        (whisperHelper || usesReadyParakeet, usesReadyParakeet || (whisperModel && vad))
    }

    /// The meeting page's "Transcription" line for the model a meeting was transcribed with.
    static func transcriptionLine(model: String) -> String {
        model == ParakeetEngine.modelName ? model : "whisper.cpp, \(model)"
    }
}

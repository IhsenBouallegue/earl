import EarlAudio
import EarlCore
import EarlFluid
import EarlLLM
import EarlStages
import EarlWhisper
import Foundation

/// The app's transcription settings, built into a `Pipeline` with the chosen
/// recognizer (whisper.cpp or Parakeet Ultra) and speaker separator. E-1's
/// `Engines` takes this over.
struct Transcriber {
    typealias Event = PipelineEvent
    typealias Output = PipelineOutput

    var engine = TranscriptionEngine.current
    var whisperPath = Prefs.whisperPath
    var modelPath = Prefs.whisperModel
    var vadModelPath = Prefs.vadModel
    var language = Prefs.language
    /// Whisper's initial prompt: the vocabulary, as a natural sentence
    /// (R1-3, Q-1). `nil` means no `--prompt`.
    var prompt: String? = VocabularyPrompt.build(vocabulary: Prefs.vocabularyTerms)
    /// Q-1: the terms `prompt` was built from, kept alongside it instead of
    /// re-parsed from the sentence. Used for `MeetingInfo.vocabularyTerms`
    /// and, tokenised, for echo detection and label stripping.
    var promptTerms: [String] = VocabularyPrompt.buildTerms(vocabulary: Prefs.vocabularyTerms)
    /// R2-2: tells voices apart on the call audio (and the mic, if asked). `nil` means off.
    var diarizer: Diarizer? = Prefs.separateSpeakers ? Diarizer() : nil
    var diarizeMic = Prefs.separateMicSpeakers
    /// R2-4: whether the call played on speakers. false (headphones) skips the echo gate.
    var usedSpeakers: Bool?

    var recognizer: any SpeechRecognizer {
        engine == .parakeetUltra ? ParakeetRecognizer(modelsDir: Prefs.parakeetModelsDir)
            : WhisperRecognizer(path: whisperPath, model: modelPath, vadModel: vadModelPath)
    }

    func transcribe(folder: URL, onEvent: @escaping @MainActor (Event) -> Void) async throws -> Output {
        var pipeline = Pipeline(recognizer: recognizer, separator: diarizer, language: language)
        pipeline.prompt = prompt
        pipeline.promptTerms = promptTerms
        pipeline.separateMic = diarizeMic
        pipeline.usedSpeakers = usedSpeakers
        return try await pipeline.transcribe(folder: folder, onEvent: onEvent)
    }
}

import Foundation
@testable import Earl
@testable import EarlCore
@testable import EarlStages

extension Pipeline {
    /// What `Transcriber()` used to be: the chosen recognizer, speaker
    /// separation and language from the settings, and the vocabulary as the
    /// prompt. The evaluations start from this and change what they test.
    static func appDefaults(_ engines: Engines = Engines()) -> Pipeline {
        var pipeline = Pipeline(recognizer: engines.recognizer(), separator: engines.separator(), language: Prefs.language)
        pipeline.prompt = VocabularyPrompt.build(vocabulary: Prefs.vocabularyTerms)
        pipeline.promptTerms = VocabularyPrompt.buildTerms(vocabulary: Prefs.vocabularyTerms)
        pipeline.separateMic = Prefs.separateMicSpeakers
        return pipeline
    }
}

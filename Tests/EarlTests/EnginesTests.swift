import Foundation
import Testing
@testable import Earl
@testable import EarlCore
@testable import EarlStages
@testable import EarlFluid

/// E-1: the one place that turns settings into engines.
struct EnginesTests {
    static func suite(engine: String?) -> UserDefaults {
        let d = UserDefaults(suiteName: "earl-engines-\(UUID().uuidString)")!
        if let engine { d.set(engine, forKey: Prefs.Key.transcriptionEngine) }
        return d
    }

    @Test func enginesFollowTheStoredChoice() {
        #expect(Engines(defaults: Self.suite(engine: "parakeetUltra")).recognizer().name == ParakeetEngine.modelName)
        let whisper = Engines(defaults: Self.suite(engine: nil))
        #expect(whisper.recognizer().name == URL(fileURLWithPath: whisper.whisperModel).lastPathComponent)
        #expect(Engines(defaults: Self.suite(engine: "somethingElse")).choice == .whisper)
    }

    /// With Parakeet chosen and downloaded, setup asks for no Whisper files (not even the VAD).
    @Test func parakeetReadyNeedsNoWhisper() {
        let files = Engines.setupFiles(usesReadyParakeet: true, whisperHelper: false, whisperModel: false, vad: false)
        let s = SetupState(transcriberPresent: files.transcriberPresent, transcriberReady: files.transcriberReady,
                           speakerModelsPresent: true, microphone: .granted, microphoneRestricted: false,
                           screenAudio: .granted, screenAudioAskedThisRun: false, notesReady: true)
        #expect(!SetupGuide.steps(s).contains(.models))
        let whisper = Engines.setupFiles(usesReadyParakeet: false, whisperHelper: true, whisperModel: true, vad: false)
        #expect(whisper.transcriberPresent && !whisper.transcriberReady)
    }

    /// A Parakeet meeting doesn't say it was transcribed by whisper.cpp.
    @Test func transcriptionLineNamesTheEngine() {
        #expect(Engines.transcriptionLine(model: ParakeetEngine.modelName) == ParakeetEngine.modelName)
        #expect(Engines.transcriptionLine(model: "large-v3-turbo") == "whisper.cpp, large-v3-turbo")
    }

    @Test func pipelineTakesTheMeetingsVocabularyAndSpeakers() {
        let info = MeetingInfo(title: "Planning", titleIsDefault: false, startedAt: Date(), duration: 600, status: .done,
                               attendees: [Attendee(name: "Priya Raman", email: "priya@example.com", isMe: false)],
                               usedSpeakers: false)
        let pipeline = Engines(defaults: Self.suite(engine: nil)).pipeline(for: info)
        #expect(pipeline.promptTerms.contains("Priya Raman"))
        #expect(pipeline.prompt?.contains("Priya Raman") == true)
        #expect(pipeline.usedSpeakers == false)
    }

    /// L-1: the live transcript is opt-in and needs its model.
    static func emptyModels() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("engines-models-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func liveTranscriptIsOffByDefault() {
        var engines = Engines(defaults: Self.suite(engine: nil))
        engines.modelsDir = Self.emptyModels()
        let model = NemotronStream.Model(location: engines.modelsDir.appendingPathComponent("live-transcript"))
        for name in ["preprocessor.mlmodelc", "encoder_v2.mlmodelc", "decoder.mlmodelc", "joint.mlmodelc", "metadata.json"] {
            try? FileManager.default.createDirectory(at: model.variantDir.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        #expect(engines.liveTranscriptModel() == nil)
        engines.defaults.set(true, forKey: Prefs.Key.liveTranscript)
        #expect(engines.liveTranscriptModel()?.variantDir == model.variantDir)
    }

    @Test func liveTranscriptNeedsItsModel() {
        var engines = Engines(defaults: Self.suite(engine: nil))
        engines.modelsDir = Self.emptyModels()
        engines.defaults.set(true, forKey: Prefs.Key.liveTranscript)
        #expect(engines.liveTranscriptModel() == nil)
    }
}

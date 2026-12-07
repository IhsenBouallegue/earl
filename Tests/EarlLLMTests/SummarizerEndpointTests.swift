import Foundation
import Testing
@testable import EarlLLM

/// E-1: the notes writer is built from values; nothing below the app reads
/// the user's settings.
struct SummarizerEndpointTests {
    static func server() -> BuiltInServer {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("earl-llm-\(UUID().uuidString)")
        return BuiltInServer(executable: nil, pidFile: dir.appendingPathComponent("llama-server.pid"),
                             log: dir.appendingPathComponent("llama-server.log"), modelsDir: dir)
    }

    @Test func summarizerTakesItsEndpoint() {
        let s = Summarizer(baseURL: "http://127.0.0.1:9/v1", model: "example-model", backend: .lmStudio(model: "example-model"),
                           builtInServer: Self.server(), vocabulary: ["Example AG"], reasoning: false)
        #expect(s.baseURL == "http://127.0.0.1:9/v1")
        #expect(s.model == "example-model")
        #expect(!s.reasoning)
        #expect(s.vocabularyLine.contains("Example AG"))
        // Without the app's tidy step, notes pass through unchanged.
        #expect(s.tidyListening("- [ ] Reach out if you have questions") == "- [ ] Reach out if you have questions")
    }

    @Test func builtInModelsLiveInTheGivenFolder() {
        let dir = URL(fileURLWithPath: "/tmp/earl-models")
        let model = BuiltInModel.all[0]
        #expect(model.path(in: dir).path == "/tmp/earl-models/llm/" + model.file)
        #expect(model.fileURL(in: dir) == nil)
    }
}

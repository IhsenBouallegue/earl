import Foundation
import Testing
@testable import Earl
@testable import EarlCore
@testable import EarlLLM

/// A server that isn't LM Studio: no native API, only `/v1/models`, which
/// says the context the way vLLM and its kin do (`max_model_len`).
final class MockOtherServer: URLProtocol, @unchecked Sendable {
    static let host = "earl-other.test"
    static let baseURL = "http://\(host)/v1"
    nonisolated(unsafe) static var models = #"{"object":"list","data":[{"id":"org/served-model","object":"model","max_model_len":32768}]}"#
    private static let registered: Void = { URLProtocol.registerClass(MockOtherServer.self) }()
    static func register() { _ = registered }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let found = url.path == "/v1/models"
        let response = HTTPURLResponse(url: url, statusCode: found ? 200 : 404, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((found ? Self.models : "{}").utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized)
struct NotesServerTests {
    @Test func everyWayOfSayingTheContextIsRead() throws {
        func model(_ json: String) throws -> LLMModel { try JSONDecoder().decode(LLMModel.self, from: Data(json.utf8)) }
        #expect(try model(#"{"id":"a","max_model_len":32768}"#).servedContext == 32768)
        #expect(try model(#"{"id":"a","context_length":40960}"#).servedContext == 40960)
        #expect(try model(#"{"id":"a","loaded_context_length":16384,"max_model_len":32768}"#).servedContext == 16384)
        #expect(try model(#"{"id":"a"}"#).servedContext == nil)
    }

    @Test func anotherServersContextIsUsed() async {
        MockOtherServer.register()
        let info = await Summarizer.modelInfo(baseURL: MockOtherServer.baseURL, id: "org/served-model")
        #expect(info?.servedContext == 32768)
        #expect(await NotesEngine.serverModels(MockOtherServer.baseURL) == ["org/served-model"])
    }

    /// A picked server that's off fails with its own message; Earl doesn't
    /// start LM Studio in its place.
    @Test func aServerThatsOffFailsWithoutLMStudio() async {
        var s = Summarizer()
        s.backend = .custom(url: "http://127.0.0.1:9/v1")
        s.baseURL = "http://127.0.0.1:9/v1"
        s.model = "org/served-model"
        let statuses = Statuses()
        do {
            _ = try await s.test { event in if case .status(let text) = event { statuses.add(text) } }
            Issue.record("expected a failure")
        } catch {
            #expect(error.localizedDescription.contains("Can't reach 127.0.0.1:9"))
            #expect(error.localizedDescription.contains("pick another writer"))
        }
        #expect(!statuses.all.contains { $0.contains("LM Studio") })
    }

    @Test func eachWriterSaysWhyItCantWrite() {
        #expect(Summarizer.unreachable(.ollama(model: "a"), baseURL: "").hasPrefix("Ollama isn't running."))
        #expect(Summarizer.unreachable(.lmStudio(model: "a"), baseURL: "").hasPrefix("LM Studio isn't running."))
        #expect(Summarizer.unreachable(.custom(url: "http://localhost:8098/v1"), baseURL: "http://localhost:8098/v1")
                .hasPrefix("Can't reach localhost:8098."))
    }
}

private final class Statuses: @unchecked Sendable {
    private let lock = NSLock()
    private var list: [String] = []
    var all: [String] { lock.withLock { list } }
    func add(_ s: String) { lock.withLock { list.append(s) } }
}

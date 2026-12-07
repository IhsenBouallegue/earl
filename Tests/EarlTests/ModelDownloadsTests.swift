import Foundation
import Testing
@testable import Earl
@testable import EarlStages

/// E-1: one download state for every model.
@MainActor
struct ModelDownloadsTests {
    /// A model in a temp folder: `download` writes a file, reporting 0.5 then 1,
    /// unless it's told to fail or to wait until cancelled.
    struct FakeModel: DownloadableModel {
        enum Mode { case succeed, fail, hang }
        var id = "fake-\(UUID().uuidString)"
        var name = "Example model"
        var mode = Mode.succeed
        var location: URL { FileManager.default.temporaryDirectory.appendingPathComponent(id) }
        var isInstalled: Bool { FileManager.default.fileExists(atPath: location.appendingPathComponent("done").path) }
        var installedBytes: Int64? { isInstalled ? 4 : nil }

        func download(progress: @escaping @Sendable (Double) -> Void) async throws {
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
            try Data("half".utf8).write(to: location.appendingPathComponent("part"))
            progress(0.5)
            switch mode {
            case .fail: throw URLError(.notConnectedToInternet)
            case .hang: while true { try await Task.sleep(for: .milliseconds(10)) }
            case .succeed: try Data("done".utf8).write(to: location.appendingPathComponent("done")); progress(1)
            }
        }
    }

    static func defaults(engine: String? = nil) -> UserDefaults {
        let d = UserDefaults(suiteName: "earl-downloads-\(UUID().uuidString)")!
        if let engine { d.set(engine, forKey: Prefs.Key.transcriptionEngine) }
        return d
    }

    /// Waits for the download to finish (no progress left), at most a second.
    static func settle(_ downloads: ModelDownloads, _ id: String) async {
        for _ in 0..<100 where downloads.progress[id] != nil { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func downloadReportsProgressThenInstalled() async {
        let model = FakeModel(), downloads = ModelDownloads(defaults: Self.defaults())
        var finished = false
        downloads.download(model) { error in finished = error == nil }
        #expect(downloads.progress[model.id] == 0)
        await Self.settle(downloads, model.id)
        #expect(finished)
        #expect(downloads.progress[model.id] == nil)
        #expect(downloads.installed[model.id] == 4)
        #expect(downloads.errors[model.id] == nil)
    }

    @Test func failedDownloadKeepsTheMessage() async {
        let model = FakeModel(mode: .fail), downloads = ModelDownloads(defaults: Self.defaults())
        downloads.download(model)
        await Self.settle(downloads, model.id)
        #expect(downloads.errors[model.id]?.hasPrefix("Download failed: ") == true)
        #expect(downloads.installed[model.id] == nil)
    }

    @Test func deletingTheChosenTranscriberFallsBackToWhisper() async {
        let defaults = Self.defaults(engine: TranscriptionEngine.parakeetUltra.rawValue)
        let downloads = ModelDownloads(defaults: defaults)
        var parakeet = FakeModel(); parakeet.id = ModelDownloads.parakeetID
        try? await parakeet.download { _ in }
        downloads.delete(parakeet)
        #expect(defaults.string(forKey: Prefs.Key.transcriptionEngine) == TranscriptionEngine.whisper.rawValue)
        #expect(downloads.installed[parakeet.id] == nil)
        // Another model's deletion leaves the choice alone.
        defaults.set(TranscriptionEngine.parakeetUltra.rawValue, forKey: Prefs.Key.transcriptionEngine)
        downloads.delete(FakeModel())
        #expect(defaults.string(forKey: Prefs.Key.transcriptionEngine) == TranscriptionEngine.parakeetUltra.rawValue)
    }

    @Test func cancelLeavesNothingHalfInstalled() async {
        let model = FakeModel(mode: .hang), downloads = ModelDownloads(defaults: Self.defaults())
        downloads.download(model)
        for _ in 0..<100 where downloads.progress[model.id] != 0.5 { try? await Task.sleep(for: .milliseconds(10)) }
        downloads.cancel(model.id)
        for _ in 0..<100 where FileManager.default.fileExists(atPath: model.location.path) { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(!FileManager.default.fileExists(atPath: model.location.path))
        #expect(downloads.errors[model.id] == nil)
        #expect(downloads.installed[model.id] == nil)
    }

    /// Until the download has stopped, the row keeps its progress (and Cancel),
    /// so Download never shows while a click on it would do nothing.
    @Test func cancelKeepsTheRowBusyUntilTheDownloadStops() async {
        let model = FakeModel(mode: .hang), downloads = ModelDownloads(defaults: Self.defaults())
        downloads.download(model)
        for _ in 0..<100 where downloads.progress[model.id] != 0.5 { try? await Task.sleep(for: .milliseconds(10)) }
        downloads.cancel(model.id)
        #expect(downloads.progress[model.id] != nil)
        await Self.settle(downloads, model.id)
        #expect(downloads.progress[model.id] == nil)
        #expect(!downloads.isBusy(model.id))
        var again = model; again.mode = .succeed
        downloads.download(again)
        await Self.settle(downloads, model.id)
        #expect(downloads.installed[model.id] == 4)
    }

    /// Sizes are known from the start, so a ready model never flashes "Download".
    @Test func installedModelsAreKnownAtStart() async throws {
        let model = FakeModel()
        try await model.download { _ in }
        let downloads = ModelDownloads(defaults: Self.defaults(), models: [model, FakeModel()])
        #expect(downloads.installed[model.id] == 4)
        #expect(downloads.installed.count == 1)
    }
}

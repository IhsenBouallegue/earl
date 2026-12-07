import EarlCore
import EarlAudio
import EarlStages
import EarlWhisper
import EarlFluid
import EarlLLM
import EarlFluid
import EarlLLM
import Foundation
import SwiftUI

// Parakeet Ultra's setting and download state; the engine is in EarlFluid.

extension Prefs.Key {
    static let transcriptionEngine = "transcriptionEngine"
}

/// Which transcriber Earl runs. Stored as its raw value.
enum TranscriptionEngine: String, CaseIterable {
    case whisper
    case parakeetUltra

    static var current: TranscriptionEngine {
        Prefs.defaults.string(forKey: Prefs.Key.transcriptionEngine).flatMap(TranscriptionEngine.init) ?? .whisper
    }

    /// The model the job and the menu bar name: Whisper's file, or Parakeet Ultra.
    static var currentModelName: String {
        current == .parakeetUltra ? ParakeetEngine.modelName : WhisperModelOption.displayName(forPath: Prefs.whisperModel)
    }

    /// Whether the chosen transcriber can run now.
    static var currentIsInstalled: Bool {
        current == .parakeetUltra ? ParakeetEngine.isInstalled
            : FileManager.default.fileExists(atPath: Prefs.whisperModel)
    }
}

extension Prefs {
    /// FluidAudio keeps the model's repo in a folder of its own under this one.
    static let parakeetModelsDir = modelsDir.appendingPathComponent("parakeet", isDirectory: true)
}

/// Parakeet Ultra in Earl's models folder.
extension ParakeetEngine {
    static var repoDir: URL { repoDir(in: Prefs.parakeetModelsDir) }

    static var isInstalled: Bool { isInstalled(in: Prefs.parakeetModelsDir) }

    static var installedBytes: Int64 {
        let files = FileManager.default.enumerator(at: repoDir, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let url = files?.nextObject() as? URL {
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await download(to: Prefs.parakeetModelsDir, progress: progress)
    }
}

/// Download state of Parakeet Ultra, shared by Settings and processing.
@MainActor
final class ParakeetModel: ObservableObject {
    static let shared = ParakeetModel()

    @Published private(set) var installedBytes: Int64?
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?

    private var task: Task<Void, Never>?

    init() { refresh() }

    func refresh() {
        installedBytes = ParakeetEngine.isInstalled ? ParakeetEngine.installedBytes : nil
    }

    func download() {
        guard task == nil else { return }
        error = nil
        progress = 0
        task = Task {
            do {
                try await ParakeetEngine.download { p in
                    Task { @MainActor in if self.progress != nil { self.progress = p } }
                }
                // Downloading it is choosing it.
                Prefs.defaults.set(TranscriptionEngine.parakeetUltra.rawValue, forKey: Prefs.Key.transcriptionEngine)
            } catch {
                if !Task.isCancelled { self.error = "Download failed: \(error.localizedDescription)" }
            }
            progress = nil
            task = nil
            refresh()
        }
    }

    func cancel() { task?.cancel() }

    func delete() {
        try? FileManager.default.trashItem(at: ParakeetEngine.repoDir, resultingItemURL: nil)
        if TranscriptionEngine.current == .parakeetUltra {
            Prefs.defaults.set(TranscriptionEngine.whisper.rawValue, forKey: Prefs.Key.transcriptionEngine)
        }
        refresh()
    }
}

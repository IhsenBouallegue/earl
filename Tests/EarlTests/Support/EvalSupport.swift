import Foundation
@testable import Earl
@testable import EarlCore
@testable import EarlFluid

/// What the evaluations still in the tests share (the speaker model, scratch
/// folders, formatting). The speech, speaker and echo evaluations moved to
/// the bench (tools/lab.sh); the rest follow in E-1's Task 10.
enum EvalSupport {
    static let env = ProcessInfo.processInfo.environment
    /// `EARL_EVAL_MODELS`: the speaker model's folder, downloaded there if missing.
    static let modelsDir = env["EARL_EVAL_MODELS"].map { URL(fileURLWithPath: $0, isDirectory: true) }

    static func diarizer() async throws -> Diarizer {
        let diarizer = Diarizer(modelsDir: modelsDir!)
        if !diarizer.isInstalled {
            let started = Date()
            try await diarizer.download { _ in }
            print("[eval] downloaded speaker model in \(fmt(Date().timeIntervalSince(started))) s, \(diarizer.installedBytes) bytes")
        }
        return diarizer
    }

    static func fmt(_ x: Double) -> String { String(format: "%.1f", x) }
    static func pct(_ a: Int, _ b: Int) -> String { String(format: "%.1f %%", 100 * Double(a) / Double(max(1, b))) }

    static func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("earl-eval-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Swift Testing may run the test on the main thread, where
    /// `Process.waitUntilExit` never sees the process end.
    static func offMain(_ body: @escaping @Sendable () async throws -> Void) async throws {
        try await Task.detached(operation: body).value
    }
}

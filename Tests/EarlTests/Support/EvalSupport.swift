import Foundation

/// What the slow tests left in EarlTests share. The evaluations themselves
/// moved to the bench (`tools/lab.sh`, E-1).
enum EvalSupport {
    /// Swift Testing may run the test on the main thread, where
    /// `Process.waitUntilExit` never sees the process end.
    static func offMain(_ body: @escaping @Sendable () async throws -> Void) async throws {
        try await Task.detached(operation: body).value
    }
}

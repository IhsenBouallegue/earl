import Foundation

package enum PipelineError: LocalizedError {
    case message(String)

    package var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}

/// Appends lines to a log file from several tasks at once.
package final class LogFile: @unchecked Sendable {
    private let handle: FileHandle?
    private let lock = NSLock()

    package init(_ url: URL?) {
        guard let url else { handle = nil; return }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    package func write(_ line: String) {
        lock.withLock { try? handle?.write(contentsOf: Data((line + "\n").utf8)) }
    }

    deinit { try? handle?.close() }
}

package enum ProcessRunner {
    /// Runs an executable to completion, handing each line of stdout and stderr
    /// to `onLine` as it arrives. Cancelling the task terminates the process.
    package static func run(_ executable: String, _ args: [String], log: URL? = nil,
                    onLine: (@Sendable (_ line: String, _ isError: Bool) async -> Void)? = nil) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let logFile = LogFile(log)
        let name = URL(fileURLWithPath: executable).lastPathComponent
        // Wait for the exit through terminationHandler: waitUntilExit() on a
        // concurrency thread sometimes never returns once the process has ended.
        let exited = AsyncStream<Void> { done in
            process.terminationHandler = { _ in done.finish() }
        }

        try await withTaskCancellationHandler {
            try process.run()
            logFile.write("$ \(name) \(args.joined(separator: " "))")
            await withTaskGroup(of: Void.self) { group in
                for (pipe, isError) in [(out, false), (err, true)] {
                    group.addTask {
                        for await line in lines(of: pipe.fileHandleForReading) {
                            logFile.write(line)
                            await onLine?(line, isError)
                        }
                    }
                }
            }
            for await _ in exited {}
            try Task.checkCancellation()
            guard process.terminationStatus == 0 else {
                let hint = log.map { " See \($0.lastPathComponent) in the meeting folder." } ?? ""
                throw PipelineError.message("\(name) failed (exit code \(process.terminationStatus)).\(hint)")
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// The lines of a pipe. Reads on a dispatch thread: `FileHandle.bytes`
    /// blocks a Swift concurrency thread per pipe, and when those run out the
    /// other pipe isn't drained and the process stalls on a full pipe.
    private static func lines(of handle: FileHandle) -> AsyncStream<String> {
        AsyncStream { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var buffer = Data()
                func emit(upTo end: Data.Index) {
                    let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
                    if !line.isEmpty { continuation.yield(line) }
                }
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let end = buffer.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                        emit(upTo: end)
                        buffer.removeSubrange(buffer.startIndex...end)
                    }
                }
                emit(upTo: buffer.endIndex)
                continuation.finish()
            }
        }
    }
}

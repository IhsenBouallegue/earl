import EarlCore
import Foundation

/// Real meetings are only ever worked on as copies under $TMPDIR or /tmp,
/// never in ~/Meetings (the reprocess tool and the bench's golden set).
package enum SafeCopy {
    package static func check(_ folder: URL, tmp: String = ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp") throws {
        let path = folder.standardizedFileURL.path
        let meetingsRoot = FileManager.default.homeDirectoryForCurrentUser.path + "/Meetings"
        guard path != meetingsRoot, !path.hasPrefix(meetingsRoot + "/") else {
            throw PipelineError.message("Refusing to reprocess anything under ~/Meetings.")
        }
        let allowed = [URL(fileURLWithPath: tmp).standardizedFileURL.path, "/tmp"]
        guard allowed.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else {
            throw PipelineError.message("reprocess.sh only runs on a copy under $TMPDIR or /tmp (got \(path)).")
        }
    }
}

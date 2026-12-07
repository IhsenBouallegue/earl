import Foundation

/// E-1: a model Earl can download, show and delete: a Whisper file, the
/// built-in note writer, or one of FluidAudio's model folders. The app keeps
/// one download state for all of them (`ModelDownloads`).
package protocol DownloadableModel: Sendable {
    /// Stable key for its download state: a file name or a folder's name.
    var id: String { get }
    var name: String { get }
    /// What Delete moves to the Trash, and what a cancelled download leaves behind.
    var location: URL { get }
    var isInstalled: Bool { get }
    var installedBytes: Int64? { get }
    /// Puts the model in `location`, reporting 0...1. Stops when its task is cancelled.
    func download(progress: @escaping @Sendable (Double) -> Void) async throws
}

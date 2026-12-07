import Foundation

/// E-1: one bench run, printed as a Markdown table and kept as JSON outside the repo.
struct Scorecard: Codable {
    var step: String
    var engine: String
    var set: String
    var rows: [Row]

    struct Row: Codable {
        var meeting: String
        var engine: String
        /// Shares 0...1; nil when the set has no answer key.
        var wordsLost: Double?
        var lostInOverlaps: Double?
        var rightSpeaker: Double?
        var wallSeconds: Double
        var cpuSeconds: Double
        var peakMB: Double
        /// What only this step measures (voices found, echo words, …).
        var extra: [String: Double] = [:]
    }

    /// Meetings in the order they ran; on each, the default engine's row first.
    func markdown(defaultEngine: String) -> String {
        let extras = Array(Set(rows.flatMap(\.extra.keys))).sorted()
        func pct(_ x: Double?) -> String { x.map { String(format: "%.1f %%", $0 * 100) } ?? "–" }
        func num(_ x: Double) -> String { x == x.rounded() && abs(x) < 1e9 ? String(Int(x)) : String(format: "%.2f", x) }
        var lines = [
            "| Meeting | Engine | Words lost | In overlaps | Right speaker | Wall s | CPU s | Peak MB |"
                + extras.map { " \($0) |" }.joined(),
            "|---|---|---|---|---|---|---|---|" + String(repeating: "---|", count: extras.count),
        ]
        var meetings: [String] = []
        for r in rows where !meetings.contains(r.meeting) { meetings.append(r.meeting) }
        for meeting in meetings {
            let here = rows.filter { $0.meeting == meeting }
            let ordered = here.filter { $0.engine == defaultEngine } + here.filter { $0.engine != defaultEngine }
            for r in ordered {
                lines.append("| \(r.meeting) | \(r.engine) | \(pct(r.wordsLost)) | \(pct(r.lostInOverlaps)) | \(pct(r.rightSpeaker)) | "
                             + String(format: "%.1f | %.1f | %.0f |", r.wallSeconds, r.cpuSeconds, r.peakMB)
                             + extras.map { k in " \(r.extra[k].map(num) ?? "–") |" }.joined())
            }
        }
        return lines.joined(separator: "\n")
    }

    /// `~/Library/Application Support/Earl/lab/<date>-<step>.json`: never in the repo.
    static func outputURL(step: LabOptions.Step, date: Date) -> URL {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd-HHmmss"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Earl/lab", isDirectory: true)
            .appendingPathComponent("\(format.string(from: date))-\(step.rawValue).json")
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url)
    }
}

/// Wall time, CPU time (this process and the helpers it ran, like whisper-cli)
/// and the peak memory of one run: this process's footprint plus its helper
/// processes', sampled every 50 ms while the run lasts.
struct Usage {
    static func cpu() -> Double {
        var me = rusage(), children = rusage()
        getrusage(RUSAGE_SELF, &me)
        getrusage(RUSAGE_CHILDREN, &children)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(me.ru_utime) + s(me.ru_stime) + s(children.ru_utime) + s(children.ru_stime)
    }

    /// Bytes in use now by this process and its child processes.
    static func footprint() -> UInt64 {
        var total = footprint(of: getpid())
        var pids = [pid_t](repeating: 0, count: 64)
        let n = pids.withUnsafeMutableBytes { proc_listchildpids(getpid(), $0.baseAddress, Int32($0.count)) }
        for pid in pids.prefix(Int(max(0, n))) where pid > 0 { total += footprint(of: pid) }
        return total
    }

    static func footprint(of pid: pid_t) -> UInt64 {
        var info = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return ok == 0 ? info.ri_phys_footprint : 0
    }

    /// The highest footprint seen between `start` and `stop`.
    final class Sampler: @unchecked Sendable {
        private let lock = NSLock()
        private var peak: UInt64 = 0
        private var running = true

        func start() {
            peak = Usage.footprint()
            Thread.detachNewThread { [self] in
                while lock.withLock({ running }) {
                    let now = Usage.footprint()
                    lock.withLock { peak = max(peak, now) }
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
        }

        func stop() -> Double {
            let now = Usage.footprint()
            return lock.withLock {
                running = false
                return Double(max(peak, now)) / 1_048_576
            }
        }
    }

    /// Runs `body`, returning its value and the wall, CPU and peak memory it took.
    static func measure<T>(_ body: () async throws -> T) async rethrows -> (T, wall: Double, cpu: Double, peakMB: Double) {
        let sampler = Sampler()
        sampler.start()
        let before = cpu(), started = Date()
        let value: T
        do { value = try await body() } catch { _ = sampler.stop(); throw error }
        let wall = Date().timeIntervalSince(started), used = cpu() - before
        return (value, wall, used, sampler.stop())
    }
}

import Foundation

package enum Format {
    package static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    package static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "\(s) s" }
        let m = s / 60
        if m < 60 { return s % 60 == 0 || m >= 10 ? "\(m) min" : "\(m) min \(s % 60) s" }
        return "\(m / 60) h \(m % 60) min"
    }
}

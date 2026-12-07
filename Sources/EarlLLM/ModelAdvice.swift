import EarlCore
import Foundation

// MARK: - Recommendation

package enum ModelAdvice {
    /// The strongest general model that fits in memory: the most parameters,
    /// then the finer quantization. A model fits when what it holds in memory
    /// takes under half of it (45 %), which leaves room for the context and other apps.
    package static func recommended(_ models: [LMStudioModel], memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String? {
        let fitting = models.filter { m in
            guard m.isLLM, let size = m.memoryBytes, m.billions != nil else { return false }
            return Double(size) <= Double(memory) * 0.45
        }
        return fitting.max { a, b in
            let key = { (m: LMStudioModel) in (m.billions ?? 0, m.quantization?.bits_per_weight ?? 0, m.size_bytes ?? 0) }
            return key(a) < key(b)
        }?.key
    }

    /// "27B · Q4_K_M · 17.7 GB"
    package static func sizeText(_ m: LMStudioModel) -> String {
        [m.params_string ?? m.billions.map { "\(Int($0))B" }, m.quantization?.name,
         m.size_bytes.map { Format.bytes($0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

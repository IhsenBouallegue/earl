import Foundation

// MARK: - Editing

/// Renaming and merging, on plain values so they can be tested.
package enum SpeakerEdit {
    package static func rename(_ speakers: [Speaker], id: String, to name: String?, source: Speaker.NameSource?,
                       evidence: String? = nil) -> [Speaker] {
        speakers.map { s in
            guard s.id == id else { return s }
            var s = s
            let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            s.name = name.isEmpty ? nil : name
            s.nameSource = name.isEmpty ? nil : source
            s.evidence = name.isEmpty ? nil : evidence
            return s
        }
    }

    /// Makes `from` part of `into`: its turns take `into`'s ID, talk time adds
    /// up, the voice prints are averaged by talk time, and consecutive turns of
    /// the merged speaker join up. `into` keeps its name, or takes `from`'s.
    package static func merge(turns: [Turn], speakers: [Speaker], from: String, into: String) -> (turns: [Turn], speakers: [Speaker]) {
        guard from != into, let a = speakers.first(where: { $0.id == from }),
              let bi = speakers.firstIndex(where: { $0.id == into }) else { return (turns, speakers) }
        var b = speakers[bi]
        b.embedding = weightedMean(b.embedding, b.seconds, a.embedding, a.seconds)
        b.seconds += a.seconds
        if (b.name ?? "").isEmpty, let name = a.name, !name.isEmpty {
            b.name = name
            b.nameSource = a.nameSource
            b.evidence = a.evidence
        }
        var merged = speakers
        merged[bi] = b
        merged.removeAll { $0.id == from }

        let renamed = turns.map { t -> Turn in
            var t = t
            if t.speakerID == from { t.speakerID = into }
            return t
        }
        return (join(renamed, speakerID: into), merged)
    }

    /// Joins consecutive turns of one speaker, by the same rules as `Pipeline.buildTurns`.
    package static func join(_ turns: [Turn], speakerID: String) -> [Turn] {
        var out: [Turn] = []
        for turn in turns.sorted(by: { $0.start < $1.start }) {
            if var last = out.last, last.speakerID == speakerID, turn.speakerID == speakerID, last.speaker == turn.speaker,
               turn.start - last.end < 4, last.text.count + turn.text.count < 1200 {
                last.text += " " + turn.text
                last.end = max(last.end, turn.end)
                out[out.count - 1] = last
            } else {
                out.append(turn)
            }
        }
        return out
    }

    package static func weightedMean(_ a: [Float], _ wa: Double, _ b: [Float], _ wb: Double) -> [Float] {
        guard !b.isEmpty, b.count == a.count else { return a.isEmpty ? b : a }
        let total = max(wa + wb, 1e-9)
        return zip(a, b).map { Float((Double($0) * wa + Double($1) * wb) / total) }
    }

    package static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in a.indices {
            dot += a[i] * b[i]
            na += a[i] * a[i]
            nb += b[i] * b[i]
        }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : 0
    }

    /// Transcribe Again on the same audio gives near-identical voice prints.
    /// Even the same person diarized from two different halves of a call
    /// scores 0.90 and up, while different people stay at 0.59 and below
    /// (synthetic meetings, see SpeakerNamesEvalTests), so 0.75 sits between.
    package static let carryOverThreshold: Float = 0.75

    /// Transcribe Again makes new speakers. Gives each the confirmed name of
    /// the old speaker with the most similar voice print on the same track,
    /// one to one, when they are similar enough.
    package static func carryOver(from old: [Speaker], to new: [Speaker], threshold: Float = carryOverThreshold) -> [Speaker] {
        let named = old.filter { $0.nameSource == .confirmed && !($0.name ?? "").isEmpty && !$0.embedding.isEmpty }
        var pairs: [(new: Int, old: Int, score: Float)] = []
        for (i, n) in new.enumerated() where !n.embedding.isEmpty {
            for (j, o) in named.enumerated() where o.track == n.track {
                let score = cosine(n.embedding, o.embedding)
                if score >= threshold { pairs.append((i, j, score)) }
            }
        }
        var out = new
        var usedNew = Set<Int>(), usedOld = Set<Int>()
        for pair in pairs.sorted(by: { $0.score > $1.score }) where !usedNew.contains(pair.new) && !usedOld.contains(pair.old) {
            usedNew.insert(pair.new)
            usedOld.insert(pair.old)
            out[pair.new].name = named[pair.old].name
            out[pair.new].nameSource = .confirmed
            out[pair.new].evidence = nil
        }
        return out
    }
}

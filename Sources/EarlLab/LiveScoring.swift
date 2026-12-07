import EarlFluid
import EarlStages
import EarlTestKit
import FluidAudio
import Foundation

/// R2-5, moved from LiveSpeakersEvalTests (E-1): a meeting's call track played
/// through the app's live tracker in 100 ms chunks, as the stage gets them,
/// scored against `truth.json`.
enum LiveScoring {
    static let chunk = 1600 // 100 ms at 16 kHz

    /// One step of a run: the voice the tracker holds as talking.
    struct Step { var time: Double; var face: Int? }

    struct Run {
        var steps: [Step] = []
        /// Face -> when it appeared.
        var faces: [Int: Double] = [:]
        var seconds: Double = 0
    }

    // MARK: Option A

    /// Runs the app's tracker with the streaming model, as the stage does.
    static func runA(_ audio: [Float], models: SortformerModels, config: SortformerConfig) -> Run {
        let tracker = LiveSpeakerTracker(diarizer: SortformerStream(models: models, config: config))
        var run = Run()
        var i = 0
        let started = Date()
        while i < audio.count {
            let end = min(audio.count, i + chunk)
            tracker.process(system: Array(audio[i..<end]), mic: [])
            i = end
            for f in tracker.faces.faces where run.faces[f.index] == nil { run.faces[f.index] = f.confirmedAt }
            run.steps.append(Step(time: Double(end) / 16000, face: tracker.mouthVoice))
        }
        run.seconds = Date().timeIntervalSince(started)
        return run
    }

    // MARK: Scoring

    struct Score: CustomStringConvertible {
        var name = ""
        var speakers = 0
        var faces = 0
        var accuracy = 0.0
        var singleSteps = 0
        var firstFace: [String: (wall: Double?, talk: Double?)] = [:]
        var spurious = 0
        var merged: [String] = []
        var medianSwitch: Double?
        var realTime = 0.0

        var description: String {
            let appear = firstFace.keys.sorted().map { id -> String in
                let f = firstFace[id]!
                guard let talk = f.talk else { return "\(id) never" }
                return String(format: "%@ %.1f s talk (%.0f s in)", id, talk, f.wall ?? 0)
            }.joined(separator: ", ")
            return String(format: "%@: %d voices, %d faces (%d spurious, merged: %@); active face right %.1f %% of %d single-talk steps; median identity switch %@; %.3f s per s of audio\n    own face after: %@",
                          name, speakers, faces, spurious, merged.isEmpty ? "none" : merged.joined(separator: " "),
                          accuracy * 100, singleSteps, medianSwitch.map { String(format: "%.1f s", $0) } ?? "–", realTime, appear)
        }
    }

    static func score(_ run: Run, truth: SyntheticTruth, name: String) -> Score {
        let them = truth.utterances.filter { $0.track == "Them" }
        func single(_ t: Double) -> String? {
            let on = them.filter { $0.start <= t && t < $0.end }
            return on.count == 1 ? on[0].speaker : nil
        }
        // Each face stands for the true speaker it's most often active for.
        var votes: [Int: [String: Int]] = [:]
        var truthAt: [String?] = []
        for s in run.steps {
            let t = single(s.time - 0.05)
            truthAt.append(t)
            if let t, let f = s.face { votes[f, default: [:]][t, default: 0] += 1 }
        }
        let mapping = votes.mapValues { $0.max { $0.value < $1.value }!.key }
        var score = Score(name: name)
        score.speakers = Set(them.map(\.speaker)).count
        score.faces = run.faces.count
        let singles = run.steps.indices.filter { truthAt[$0] != nil }
        score.singleSteps = singles.count
        score.accuracy = Double(singles.filter { i in run.steps[i].face.flatMap { mapping[$0] } == truthAt[i] }.count)
            / Double(max(1, singles.count))
        // A speaker's own face: the earliest face mapped to them. Faces beyond one
        // per speaker are spurious; speakers without one were merged into someone.
        var owners: [String: [Int]] = [:]
        for (f, s) in mapping where run.faces[f] != nil { owners[s, default: []].append(f) }
        score.spurious = run.faces.count - owners.count
        for id in Set(them.map(\.speaker)).sorted() {
            let first = them.filter { $0.speaker == id }.map(\.start).min() ?? 0
            guard let face = owners[id]?.min(by: { run.faces[$0]! < run.faces[$1]! }), let at = run.faces[face] else {
                score.firstFace[id] = (nil, nil)
                score.merged.append(id)
                continue
            }
            let talk = them.filter { $0.speaker == id }.reduce(0.0) { $0 + max(0, min($1.end, at) - $1.start) }
            score.firstFace[id] = (at - first, talk)
        }
        // Identity switch: from the start of a turn by a new speaker, how long
        // until the active face is theirs (when they have one).
        var switches: [Double] = []
        let turns = them.filter { $0.kind == .turn }.sorted { $0.start < $1.start }
        for (prev, turn) in zip(turns, turns.dropFirst()) where prev.speaker != turn.speaker {
            guard owners[turn.speaker] != nil else { continue }
            let hit = run.steps.first { $0.time >= turn.start && $0.time <= turn.end && $0.face.flatMap { mapping[$0] } == turn.speaker }
            if let hit, run.faces[hit.face!]! <= turn.start { switches.append(hit.time - turn.start) }
        }
        switches.sort()
        score.medianSwitch = switches.isEmpty ? nil : switches[switches.count / 2]
        score.realTime = run.seconds / (run.steps.last?.time ?? 1)
        return score
    }
}

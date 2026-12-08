import EarlCore
import EarlFluid
import EarlStages
import EarlTestKit
import Foundation

/// L-1: the live transcript, scored without a model.
enum LiveScore {
    static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Share of the reference's words (as a multiset) that the live text has.
    static func recall(live: String, reference: String) -> Double {
        let want = tokens(reference)
        guard !want.isEmpty else { return 0 }
        var have: [String: Int] = [:]
        for t in tokens(live) { have[t, default: 0] += 1 }
        var found = 0
        for t in want where (have[t] ?? 0) > 0 { have[t]! -= 1; found += 1 }
        return Double(found) / Double(want.count)
    }

    /// Share of the text's sentences (runs of at least 4 words between
    /// . ? ! or a line break) that read as English.
    static func englishShare(_ text: String) -> Double {
        let sentences = text.split { ".?!\n".contains($0) }.map(String.init).filter { tokens($0).count >= 4 }
        guard !sentences.isEmpty else { return 0 }
        return Double(sentences.filter { NotesScoring.detectLanguage($0) == "en" }.count) / Double(sentences.count)
    }

    /// The value below which `share` of the values fall.
    static func percentile(_ values: [Double], _ share: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * share).rounded()))]
    }
}

extension Steps {
    /// One track through a live recognizer in 100 ms slices, as the stage gets
    /// them: the words, how long after a word ended it appeared (the audio fed
    /// so far plus the time the call took, as if fed in real time), the time
    /// spent, and the footprint at each tenth of the track.
    struct LiveRun {
        var words: [TimedWord] = []
        var lags: [Double] = []
        var busy = 0.0
        var resets = 0
        var footprints: [Double] = []
    }

    static func liveRun(_ samples: [Float], _ stream: NemotronStream, resetAfter: Double) async throws -> LiveRun {
        var run = LiveRun()
        let slice = 1600
        var lastWordEnd = 0.0, saidSinceReset = false
        var next = 0
        for start in stride(from: 0, to: samples.count, by: slice) {
            let end = min(samples.count, start + slice)
            let began = Date()
            let words = try await stream.feed(Array(samples[start..<end]))
            let took = Date().timeIntervalSince(began)
            run.busy += took
            let now = Double(end) / 16000
            for w in words { run.lags.append(now + took - w.end) }
            run.words += words
            if let last = words.last { lastWordEnd = last.end; saidSinceReset = true }
            if resetAfter > 0, saidSinceReset, now - lastWordEnd > resetAfter {
                run.words += await stream.pending()
                await stream.reset()
                run.resets += 1
                saidSinceReset = false
            }
            if end >= next * samples.count / 10 {
                run.footprints.append(Double(Usage.footprint()) / 1_048_576)
                next += 1
            }
        }
        run.words += await stream.pending()
        return run
    }

    /// L-1: Nemotron streaming on both tracks of each meeting. Synthetic
    /// meetings: words lost (and the English speaker in `mixed`). Golden
    /// meetings: the share of Parakeet Ultra's words (`reference`, default
    /// `$TMPDIR/golden-a/<meeting>-ultra.json`) the live text has, and English
    /// sentences live and in Ultra's text.
    static func live(_ o: LabOptions, _ meetings: [LabMeeting]) async throws -> [Scorecard.Row] {
        let resetAfter = o.params["reset"].flatMap(Double.init) ?? 3
        let reference = o.params["reference"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp").appendingPathComponent("golden-a")
        var rows: [Scorecard.Row] = []
        for e in o.engines {
            let model = NemotronStream.Model(location: o.models.appendingPathComponent("live-transcript", isDirectory: true),
                                             language: e.variant ?? "auto")
            if !model.isInstalled {
                print("[lab] downloading \(NemotronStream.Model.displayName) (\(model.language)) to \(model.location.path)")
                try await model.download { _ in }
            }
            for m in meetings {
                var runs: [String: LiveRun] = [:]
                var audioSeconds = 0.0
                let (_, wall, cpu, peak) = try await Usage.measure {
                    // As in the app: both tracks' streams over one loaded copy of the model.
                    let streams = try await NemotronStream.streams(2, model: model)
                    for (i, (track, url)) in [("Them", m.system), ("Me", m.mic)].enumerated() {
                        let samples = try SynthDSP.readAudio(url)
                        audioSeconds = max(audioSeconds, Double(samples.count) / 16000)
                        runs[track] = try await liveRun(samples, streams[i], resetAfter: resetAfter)
                    }
                }
                let lags = runs.values.flatMap(\.lags)
                var extra: [String: Double] = [
                    "RTF": runs.values.map(\.busy).max().map { $0 / max(1, audioSeconds) } ?? 0,
                    "lag p50 s": LiveScore.percentile(lags, 0.5) ?? .nan,
                    "lag p95 s": LiveScore.percentile(lags, 0.95) ?? .nan,
                    "CPU s/min": cpu / max(1, audioSeconds / 60),
                    "resets": Double(runs.values.map(\.resets).reduce(0, +)),
                ]
                if let f = runs["Them"]?.footprints, f.count > 2 { extra["MB growth"] = f.last! - f[1] }
                var row = Scorecard.Row(meeting: m.name, engine: e.label, wallSeconds: wall, cpuSeconds: cpu, peakMB: peak, extra: extra)
                if let truth = m.truth {
                    let segments = runs.flatMap { track, run in
                        run.words.map { SyntheticScore.Segment(start: $0.start, end: $0.end, track: track, speaker: track, text: $0.text) }
                    }
                    let report = SyntheticScore.score(truth: truth, segments: segments)
                    row.wordsLost = report.lostShare
                    row.lostInOverlaps = report.lostInOverlapShare
                    if let english = englishLost(truth, segments) { row.extra["English speaker lost %"] = 100 * english }
                } else if let source = m.source {
                    let file = reference.appendingPathComponent("\(source)-ultra.json")
                    if let turns = try? JSONDecoder().decode([Turn].self, from: Data(contentsOf: file)) {
                        let ultra = turns.map(\.text).joined(separator: "\n")
                        let liveText = runs.values.map { $0.words.map(\.text).joined(separator: " ") }.joined(separator: "\n")
                        row.extra["Ultra words found %"] = 100 * LiveScore.recall(live: liveText, reference: ultra)
                        row.extra["English sentences % live"] = 100 * LiveScore.englishShare(liveText)
                        row.extra["English sentences % Ultra"] = 100 * LiveScore.englishShare(ultra)
                    } else {
                        print("[lab] \(m.name): no reference at \(file.lastPathComponent) in \(reference.path)")
                    }
                }
                print(String(format: "[lab] %@ %@: RTF %.3f, lag p95 %.2f s", m.name, e.label, extra["RTF"]!, extra["lag p95 s"]!))
                rows.append(row)
            }
        }
        return rows
    }
}

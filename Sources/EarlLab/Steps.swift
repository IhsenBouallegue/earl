import EarlAudio
import EarlCore
import EarlFluid
import EarlStages
import EarlTestKit
import EarlWhisper
import FluidAudio
import Foundation

/// pyannote's knobs, as `--param` (they were EARL_EVAL_THRESHOLD, _FA, … before E-1).
enum PyannoteParams {
    static let keys: Set<String> = ["threshold", "fa", "fb", "num", "reembed", "minseg", "step", "mingap", "minon", "minoff",
                                    "overlap", "overlap-segments", "exclusiveSegments", "unconstrained", "consolidate", "small", "smallsim", "fold"]

    static func apply(_ p: [String: String], to d: inout PyannoteSeparator) {
        func num(_ k: String) -> Double? { p[k].flatMap(Double.init) }
        if let x = num("threshold") { d.config.clustering.threshold = x }
        if let x = num("fa") { d.config.clustering.warmStartFa = x }
        if let x = p["num"].flatMap(Int.init) { d.config.clustering.numSpeakers = x }
        if let x = num("fb") { d.config.clustering.warmStartFb = x }
        if let x = num("reembed") { d.config.zeroVoteReembed = .init(enabled: x > 0, minDurationSeconds: x) }
        if let x = num("minseg") { d.config.embedding.minSegmentDurationSeconds = x }
        if let x = num("step") { d.config.segmentation.stepRatio = x }
        if let x = num("mingap") { d.config.postProcessing.minGapDurationSeconds = x }
        if let x = num("minon") { d.config.segmentation.minDurationOn = x }
        if let x = num("minoff") { d.config.segmentation.minDurationOff = x }
        if p["overlap"] == "1" { d.config.embedding.excludeOverlap = false }
        if p["overlap-segments"] == "1" { d.config.postProcessing.exclusiveSegments = false }
        if let x = p["exclusiveSegments"] { d.config.postProcessing.exclusiveSegments = x == "true" }
        if p["unconstrained"] == "1" { d.config.clustering.constrainedAssignment = false }
        // Small-voice consolidation: "0" off, "1" on with the defaults.
        if let x = p["consolidate"] { d.consolidation = x == "0" ? nil : d.consolidation ?? .init() }
        if d.consolidation != nil {
            if let x = num("small") { d.consolidation!.smallSeconds = x }
            if let x = num("smallsim") { d.consolidation!.minSimilarity = x }
            if let x = num("fold") { d.consolidation!.foldSeconds = x > 0 ? x : nil }
        }
    }
}

/// E-1: the bench's steps. Each builds its engines from the adapters with
/// paths given on the command line, never from Earl's settings.
enum Steps {
    static func run(_ o: LabOptions) async throws -> Scorecard {
        let rows: [Scorecard.Row]
        switch o.step {
        case .asr: rows = try await asr(o, try Sets.meetings(o))
        case .speakers: rows = try await speakers(o, try Sets.meetings(o))
        case .echo: rows = try await echo(o, try Sets.meetings(o))
        case .notes: rows = o.set == "series" ? try await series(o) : try await notes(o)
        case .names: rows = try await names(o)
        case .voices: rows = try await voices(o)
        case .liveSpeakers: rows = try await liveSpeakers(o, try Sets.meetings(o))
        case .live: rows = try await live(o, try Sets.meetings(o))
        }
        return Scorecard(step: o.step.rawValue, engine: o.engines.map(\.label).joined(separator: ","), set: o.set, rows: rows)
    }

    // MARK: - Engines from paths

    static let defaultWhisperModel = "ggml-large-v3-turbo.bin"
    static let vadFile = "ggml-silero-v5.1.2.bin"

    static func whisper(_ o: LabOptions, model: String?) throws -> WhisperRecognizer {
        let modelURL = o.models.appendingPathComponent(model ?? defaultWhisperModel)
        guard FileManager.default.fileExists(atPath: modelURL.path) else { throw LabError.missing("No Whisper model at \(modelURL.path).") }
        guard FileManager.default.isExecutableFile(atPath: o.whisperCLI) else {
            throw LabError.missing("No whisper-cli at \(o.whisperCLI); pass --whisper-cli (tools/lab.sh uses vendor/bin's).")
        }
        return WhisperRecognizer(path: o.whisperCLI, model: modelURL.path, vadModel: o.models.appendingPathComponent(vadFile).path)
    }

    static func pyannote(_ o: LabOptions) throws -> PyannoteSeparator {
        var d = PyannoteSeparator(modelsDir: o.models.appendingPathComponent("speakers", isDirectory: true))
        guard d.isInstalled else { throw LabError.missing("No speaker models in \(d.repoDir.path); download them in Earl or pass --models.") }
        PyannoteParams.apply(o.params, to: &d)
        return d
    }

    static func parakeet(_ o: LabOptions, ultra: Bool) async throws -> ParakeetRecognizer {
        let dir = o.models.appendingPathComponent("parakeet", isDirectory: true)
        guard ParakeetEngine.isInstalled(in: dir, ultra: ultra) else { throw LabError.missing("No Parakeet model in \(dir.path).") }
        // `--param mic-gate=vad+level`; the app's gate otherwise.
        let gate = o.params["mic-gate"].map { MicGate($0) } ?? .app
        let recognizer = ParakeetRecognizer(modelsDir: dir, ultra: ultra, micGate: gate)
        let log = Sets.scratch.appendingPathComponent("parakeet.log")
        try FileManager.default.createDirectory(at: Sets.scratch, withIntermediateDirectories: true)
        try await recognizer.prepare(log: log)
        return recognizer
    }

    static func segments(_ turns: [Turn], unassigned: String? = nil) -> [SyntheticScore.Segment] {
        turns.map { SyntheticScore.Segment(start: $0.start, end: $0.end, track: $0.speaker,
                                           speaker: $0.speakerID ?? unassigned ?? $0.speaker, text: $0.text) }
    }

    // MARK: - asr

    /// The `mixed` preset's English-only voice (Daniel), scored on their own:
    /// how much of a speaker who never switches language a recognizer loses.
    /// nil without that voice.
    static func englishLost(_ truth: SyntheticTruth, _ segments: [SyntheticScore.Segment]) -> Double? {
        guard let english = truth.speakers.first(where: { $0.voice == "Daniel" }), truth.preset == "mixed" else { return nil }
        var only = truth
        only.utterances = truth.utterances.filter { $0.speaker == english.id }
        only.overlaps = SyntheticTruth.overlaps(of: only.utterances)
        return SyntheticScore.score(truth: only, segments: segments).lostShare
    }

    /// The app's pipeline (both tracks, voices on the call track, no echo gate on
    /// synthetic meetings) with each recognizer; the meeting's names as the prompt.
    static func asr(_ o: LabOptions, _ meetings: [LabMeeting]) async throws -> [Scorecard.Row] {
        let separator = try pyannote(o)
        var recognizers: [String: any SpeechRecognizer] = [:]
        for e in o.engines {
            switch e.name {
            case "parakeet", "ultra": recognizers[e.label] = try await parakeet(o, ultra: e.name == "ultra")
            default: recognizers[e.label] = try whisper(o, model: e.variant)
            }
        }
        var rows: [Scorecard.Row] = []
        for meeting in meetings {
            for e in o.engines {
                let work = try Sets.workCopy(of: meeting)
                defer { try? FileManager.default.removeItem(at: work) }
                var pipeline = Pipeline(recognizer: recognizers[e.label]!, separator: separator, language: "auto")
                let names = meeting.truth?.speakers.map(\.name)
                    ?? VocabularyPrompt.attendeeTerms(meeting.info?.attendees ?? [], vocabulary: [])
                pipeline.prompt = VocabularyPrompt.build(extraNames: names, vocabulary: [])
                pipeline.promptTerms = VocabularyPrompt.buildTerms(extraNames: names, vocabulary: [])
                pipeline.usedSpeakers = meeting.truth == nil ? meeting.info?.usedSpeakers : false
                let (output, wall, cpu, peak) = try await Usage.measure { try await pipeline.transcribe(folder: work) { _ in } }
                var row = Scorecard.Row(meeting: meeting.name, engine: e.label, wallSeconds: wall, cpuSeconds: cpu, peakMB: peak,
                                        extra: ["words": Double(NotesGate.wordCount(output.turns)), "turns": Double(output.turns.count)])
                if let truth = meeting.truth {
                    let report = SyntheticScore.score(truth: truth, segments: segments(output.turns))
                    row.wordsLost = report.lostShare
                    row.lostInOverlaps = report.lostInOverlapShare
                    row.rightSpeaker = report.speakerAccuracy
                    row.extra["lost elsewhere %"] = 100 * report.lostElsewhereShare
                    if let english = englishLost(truth, segments(output.turns)) { row.extra["English speaker lost %"] = 100 * english }
                }
                print(String(format: "[lab] %@ %@: %.1f s", meeting.name, e.label, wall))
                rows.append(row)
            }
        }
        return rows
    }

    // MARK: - speakers

    /// The call track only, through Whisper and pyannote as the app runs "Them";
    /// scored on the call's voices.
    static func speakers(_ o: LabOptions, _ meetings: [LabMeeting]) async throws -> [Scorecard.Row] {
        let separator = try pyannote(o)
        let recognizer = try whisper(o, model: o.params["whisper-model"])
        var rows: [Scorecard.Row] = []
        for meeting in meetings {
            guard var truth = meeting.truth else { throw LabError.usage("speakers runs on the synthetic set.") }
            let work = try Sets.workCopy(of: meeting, tracks: ["system-16k.wav"])
            defer { try? FileManager.default.removeItem(at: work) }
            let language = ["german", "backchannel"].contains(truth.preset) ? "de" : "en"
            var pipeline = Pipeline(recognizer: recognizer, separator: separator, language: language)
            pipeline.separateMic = false
            let (output, wall, cpu, peak) = try await Usage.measure { try await pipeline.transcribe(folder: work) { _ in } }
            truth.utterances = truth.utterances.filter { $0.track == "Them" }
            truth.overlaps = SyntheticTruth.overlaps(of: truth.utterances)
            let report = SyntheticScore.score(truth: truth, segments: segments(output.turns, unassigned: "none"))
            let trueVoices = truth.speakers.filter { $0.track == "Them" }.count
            let covered = Set(report.mapping.filter { $0.key != "Them/none" }.values).count
            rows.append(Scorecard.Row(
                meeting: meeting.name, engine: "pyannote", wordsLost: report.lostShare, lostInOverlaps: report.lostInOverlapShare,
                rightSpeaker: report.speakerAccuracy, wallSeconds: wall, cpuSeconds: cpu, peakMB: peak,
                extra: ["voices found": Double(output.speakers.count), "true voices": Double(trueVoices),
                        "merged": Double(trueVoices - covered), "extra voices": Double(output.speakers.count - covered),
                        "diarization s": output.diarizationSeconds ?? 0]))
            print(String(format: "[lab] %@: right speaker %.1f %%, %d voices for %d", meeting.name, report.speakerAccuracy * 100,
                         output.speakers.count, trueVoices))
        }
        return rows
    }

    // MARK: - echo

    /// The echo gate on the mic: how much echo-only time it mutes, and the echo
    /// words left on "Me" and your words lost, raw against gate + text filter.
    static func echo(_ o: LabOptions, _ meetings: [LabMeeting]) async throws -> [Scorecard.Row] {
        let whisper = try whisper(o, model: nil)
        var rows: [Scorecard.Row] = []
        for meeting in meetings {
            guard let truth = meeting.truth else { throw LabError.usage("echo runs on the synthetic set.") }
            let ((result, analysis), wall, cpu, peak) = try await Usage.measure {
                try EchoFilter.cleanAndAnalyze(mic: meeting.mic, system: meeting.system)
            }
            defer { if let r = result { try? FileManager.default.removeItem(at: r.cleaned) } }
            guard let analysis else { throw LabError.missing("\(meeting.name): the tracks couldn't be analyzed.") }
            let frames = frameStats(truth, analysis)
            func transcribe(_ audio: URL, _ speaker: String, cache: String?) throws -> [Turn] {
                let base = meeting.folder.appendingPathComponent(cache ?? "lab-whisper-\(speaker)-clean")
                let json = base.appendingPathExtension("json")
                if cache == nil || !FileManager.default.fileExists(atPath: json.path) {
                    var args = ["-m", whisper.model, "-f", audio.path, "-l", "auto", "-oj", "-of", base.path, "-np", "-t", "8"]
                    if FileManager.default.fileExists(atPath: whisper.vadModel) { args += ["--vad", "-vm", whisper.vadModel] }
                    _ = try SynthDSP.run(whisper.path, args)
                }
                return try WhisperRecognizer.parse(json, speaker: speaker).turns
            }
            let them = try transcribe(meeting.system, "Them", cache: "lab-whisper-Them")
            let rawMe = try transcribe(meeting.mic, "Me", cache: "lab-whisper-Me")
            let cleanMe = try result.map { try transcribe($0.cleaned, "Me", cache: nil) } ?? rawMe
            let raw = SyntheticScore.score(truth: truth, segments: SyntheticScore.segments(from: them + rawMe))
            let gated = SyntheticScore.score(truth: truth, segments: SyntheticScore.segments(
                from: EchoFilter.dropEchoedSegments(them + cleanMe, youSpans: result?.youSpans)))
            let own = truth.utterances.filter { $0.track == "Me" }.reduce(0) { $0 + SyntheticScore.normalize($1.text).count }
            rows.append(Scorecard.Row(
                meeting: meeting.name, engine: "echo", wordsLost: Double(gated.lostWords(track: "Me")) / Double(max(1, own)),
                lostInOverlaps: nil, rightSpeaker: nil, wallSeconds: wall, cpuSeconds: cpu, peakMB: peak,
                extra: ["echo words raw": Double(raw.echoWordsAsMe), "echo words": Double(gated.echoWordsAsMe),
                        "own lost raw": Double(raw.lostWords(track: "Me")), "own lost": Double(gated.lostWords(track: "Me")),
                        "own words": Double(own), "echo muted %": frames.echoMuted * 100, "own muted %": frames.youMuted * 100,
                        "removed s": result?.removedSeconds ?? 0]))
            print("[lab] \(meeting.name): \(gated.echoWordsAsMe) echo words (raw \(raw.echoWordsAsMe)), \(gated.lostWords(track: "Me")) own lost")
        }
        return rows
    }

    /// Share of echo-only time muted, and of your speech muted, by frame.
    static func frameStats(_ truth: SyntheticTruth, _ a: EchoFilter.Analysis) -> (echoMuted: Double, youMuted: Double) {
        let me = truth.utterances.filter { $0.track == "Me" }
        func inMe(_ t: Double, pad: Double) -> Bool { me.contains { $0.start - pad <= t && t <= $0.end + pad } }
        var echo = 0, echoMuted = 0, you = 0, youMuted = 0
        for (i, muted) in a.mute.enumerated() {
            let t = Double(i) * EchoFilter.frameSeconds
            if inMe(t, pad: 0) {
                you += 1
                if muted { youMuted += 1 }
            } else if !inMe(t, pad: 0.3), truth.echo.contains(where: { $0.start <= t && t <= $0.end - 0.15 }) {
                echo += 1
                if muted { echoMuted += 1 }
            }
        }
        return (echo == 0 ? 0 : Double(echoMuted) / Double(echo), you == 0 ? 0 : Double(youMuted) / Double(you))
    }
}

import EarlCore
import EarlFluid
import EarlLLM
import EarlStages
import EarlTestKit
import FluidAudio
import Foundation

/// E-1 Task 10: the notes and name-guessing steps, on a local LLM server.
extension Steps {
    /// The notes writer for `lmstudio:<model>`, `ollama:<model>` or `custom:<model>`
    /// (`--param url=… context=…`, a llama-server started by hand).
    static func summarizer(_ o: LabOptions, _ e: EngineChoice, reasoningByDefault: Bool) throws -> Summarizer {
        let model = e.variant ?? NotesEngine.defaultLMStudioModel
        let url: String, backend: NotesBackend
        switch e.name {
        case "ollama": url = o.params["url"] ?? "http://localhost:11434/v1"; backend = .ollama(model: model)
        case "custom":
            guard let u = o.params["url"] else { throw LabError.usage("custom needs --param url=http://…/v1.") }
            url = u; backend = .custom(url: u)
        default: url = o.params["url"] ?? NotesEngine.defaultLMStudioURL; backend = .lmStudio(model: model)
        }
        let dir = Sets.scratch.appendingPathComponent("llm", isDirectory: true)
        let server = BuiltInServer(executable: nil, pidFile: dir.appendingPathComponent("llama-server.pid"),
                                   log: dir.appendingPathComponent("llama-server.log"), modelsDir: dir)
        let reasoning = o.params["reasoning"].map { $0 == "on" } ?? reasoningByDefault
        var s = Summarizer(baseURL: url, model: model, backend: backend, builtInServer: server, vocabulary: [], reasoning: reasoning)
        if let context = o.params["context"].flatMap(Int.init) { s.fixedContext = context }
        return s
    }

    // MARK: - notes

    /// R2-7: action items found, with the right owner, in the meeting's language.
    /// `--param prompt=old,new` compares with the prompt before R2-7; thinking
    /// is on unless `reasoning=off`.
    static func notes(_ o: LabOptions) async throws -> [Scorecard.Row] {
        let prompts = (o.params["prompt"] ?? "new").split(separator: ",").map(String.init)
        var rows: [Scorecard.Row] = []
        for e in o.engines {
            let summarizer = try summarizer(o, e, reasoningByDefault: true)
            for preset in o.presets.isEmpty ? o.step.defaultPresets : o.presets {
                for seed in o.seeds.isEmpty ? o.step.defaultSeeds : o.seeds {
                    let c = NotesScoring.makeCase(preset: preset, seed: seed, minutes: o.minutes ?? o.step.defaultMinutes)
                    for name in prompts {
                        var s = summarizer
                        s.prompt = NotesScoring.prompt(name)
                        s.prompt.language = name == "old" ? nil : NotesLanguage.resolve(setting: "auto", detected: c.meeting.info.language)
                        var thinking = 0
                        let (result, wall, cpu, peak) = try await Usage.measure {
                            try await s.summarize(c.meeting.transcriptText, context: SummaryContext(c.meeting.info, userName: nil)) { event in
                                if case .progress(_, let chars, _, _) = event { thinking = chars }
                            }
                        }
                        let (score, log) = NotesScoring.score(result.markdown, c)
                        print("[lab] \(e.label) \(preset)-\(seed) \(name) prompt: \(score.line)")
                        for l in log { print("[lab]   \(l)") }
                        rows.append(Scorecard.Row(
                            meeting: "\(preset)-\(seed)", engine: name == "new" ? e.label : "\(e.label) \(name) prompt",
                            wallSeconds: wall, cpuSeconds: cpu, peakMB: peak,
                            extra: ["owner %": 100 * Double(score.rightOwner) / Double(max(1, score.found)),
                                    "recall %": 100 * Double(score.found) / Double(max(1, score.expected)),
                                    "extra items": Double(score.extra), "language ok": Double(score.languageRight),
                                    "tok/s": result.tokensPerSecond ?? 0, "thinking chars": Double(thinking),
                                    // N-1: lines with a time, and the share of those times Earl's check kept as given.
                                    "timed %": 100 * Double(score.stamped) / Double(max(1, score.lines)),
                                    "times right %": 100 * Double(score.verified) / Double(max(1, score.stamped)),
                                    "topics": Double(score.topics)]))
                    }
                }
            }
        }
        return rows
    }

    /// S-1: given earlier notes of the series, today's Decisions and Action items
    /// copy none of them, the item that moved shows under "Since last time"
    /// (done or not), and a stand-up keeps its shape. `series-context=off`: the
    /// same meetings without it.
    static func series(_ o: LabOptions) async throws -> [Scorecard.Row] {
        var rows: [Scorecard.Row] = []
        for e in o.engines {
            let summarizer = try summarizer(o, e, reasoningByDefault: false)
            for c in SeriesCases.all {
                var s = summarizer
                s.prompt.seriesContext = o.params["series-context"] == "off" ? nil : c.context
                s.prompt.kind = c.kind
                s.prompt.language = c.language
                s.prompt.userName = "Alex"
                let (result, wall, cpu, peak) = try await Usage.measure { try await s.summarize(c.transcript) { _ in } }
                let md = result.markdown
                let today = SeriesCases.bullets(md, ["decision", "action", "entscheid", "aufgabe"]).joined(separator: "\n").lowercased()
                let copied = c.untouched.filter { today.contains($0) }
                let since = NotesSections.bullets(md, of: .since).first { $0.lowercased().contains(c.moved) }
                let right = since.map { NotesSections.isDone($0) == c.movedDone } ?? false
                let shaped = c.kind != .standup || md.contains("## Round the table")
                print("[lab] \(e.label) \(c.name): copied \(copied), since \(since.map { "\"\($0)\"" } ?? "missing") "
                      + "\(right ? "right" : "WRONG"), shape \(shaped ? "ok" : "WRONG")")
                rows.append(Scorecard.Row(meeting: c.name, engine: e.label, wallSeconds: wall, cpuSeconds: cpu, peakMB: peak,
                                          extra: ["copied": Double(copied.count), "moved right": right ? 1 : 0, "shape ok": shaped ? 1 : 0]))
            }
        }
        return rows
    }

    // MARK: - names

    /// R2-3: realistic meetings through Whisper and pyannote, then the name
    /// guesser: precision (named speakers that are right) and coverage
    /// (speakers named), with and without an attendee list, guard rules alone
    /// and corroborated (what Earl uses). Also the voice prints behind
    /// `SpeakerEdit.carryOverThreshold`. Thinking is off unless `reasoning=on`.
    static func names(_ o: LabOptions) async throws -> [Scorecard.Row] {
        let separator = try pyannote(o)
        let recognizer = try whisper(o, model: nil)
        var rows: [Scorecard.Row] = []
        var cases: [NamesCase] = []
        for seed in o.seeds.isEmpty ? o.step.defaultSeeds : o.seeds {
            cases.append(try await NamesCase.load(seed: seed, minutes: o.minutes ?? o.step.defaultMinutes,
                                                   recognizer: recognizer, separator: separator))
        }
        for e in o.engines {
            let guesser = SpeakerNameGuesser(summarizer: try summarizer(o, e, reasoningByDefault: false),
                                             reasoning: o.params["reasoning"] == "on")
            for c in cases {
                let userName = c.truth.speakers.first { $0.track == "Me" }?.name
                let attendees = c.truth.speakers.map { Attendee(name: $0.name, email: nil, isMe: $0.track == "Me") }
                for (label, list) in [("with attendees", attendees), ("without attendees", [])] {
                    let (answer, wall, cpu, peak) = try await Usage.measure {
                        try await guesser.ask(meeting: c.meeting, attendees: list, userName: userName)
                    }
                    for corroborate in [false, true] {
                        let guesses = SpeakerNameGuesser.interpret(answer, meeting: c.meeting, attendees: list,
                                                                   userName: userName, corroborate: corroborate)
                        let t = c.score(guesses)
                        let rules = corroborate ? "corroborated" : "guard only"
                        print("[lab] \(e.label) realistic-\(c.seed) \(label), \(rules): \(t.correct)/\(t.named) right, \(t.named)/\(t.eligible) named")
                        rows.append(Scorecard.Row(
                            meeting: "realistic-\(c.seed) \(label), \(rules)", engine: e.label,
                            wallSeconds: wall, cpuSeconds: cpu, peakMB: peak,
                            extra: ["precision %": 100 * Double(t.correct) / Double(max(1, t.named)),
                                    "coverage %": 100 * Double(t.named) / Double(max(1, t.eligible)),
                                    "named": Double(t.named), "right": Double(t.correct), "eligible": Double(t.eligible)]))
                    }
                }
            }
        }
        var same: [Float] = [], different: [Float] = []
        for c in cases {
            let sims = try await c.voicePrints(separator)
            same += sims.same
            different += sims.different
        }
        let ok = same.allSatisfy { $0 >= SpeakerEdit.carryOverThreshold } && different.allSatisfy { $0 < SpeakerEdit.carryOverThreshold }
        print(String(format: "[lab] voice prints: same person across halves min %.2f, different people max %.2f; threshold %.2f %@",
                     same.min() ?? .nan, different.max() ?? .nan, SpeakerEdit.carryOverThreshold, ok ? "holds" : "BROKEN"))
        rows.append(Scorecard.Row(meeting: "voice prints", engine: "pyannote", wallSeconds: 0, cpuSeconds: 0, peakMB: 0,
                                  extra: ["same min": Double(same.min() ?? .nan), "different max": Double(different.max() ?? .nan),
                                          "threshold holds": ok ? 1 : 0]))
        return rows
    }
}

/// E-1 Task 10: voice memory and the live stage.
extension Steps {
    static func voices(_ o: LabOptions) async throws -> [Scorecard.Row] {
        let diarizer = try pyannote(o)
        let root = Sets.scratch.appendingPathComponent("voices", isDirectory: true)
        let minutes = o.minutes ?? o.step.defaultMinutes
        var found: [VoiceMemory.Found] = []
        let (_, wall, cpu, peak) = try await Usage.measure {
            for seed in o.seeds.isEmpty ? o.step.defaultSeeds : o.seeds {
                for kind in VoiceMemory.Kind.allCases {
                    found += try await VoiceMemory.voices(kind, seed: seed, minutes: minutes, diarizer: diarizer, in: root).found
                }
            }
        }
        let strict = o.params["strict"].flatMap(Float.init) ?? VoiceLibrary.strictThreshold
        let invited = o.params["attendee"].flatMap(Float.init) ?? VoiceLibrary.attendeeThreshold
        return VoiceMemory.analyse(found, strict: strict, invited: invited).map {
            var row = $0
            (row.wallSeconds, row.cpuSeconds, row.peakMB) = (wall, cpu, peak)
            return row
        }
    }

    /// The app's live tracker with each streaming diarizer from Earl's models
    /// folder: Sortformer (the app's), or Nemotron 3 (`nemotron3[:<preset>]`,
    /// `low` by default), downloaded into `live-speakers-nemotron3` on first use.
    static func liveSpeakers(_ o: LabOptions, _ meetings: [LabMeeting]) async throws -> [Scorecard.Row] {
        var rows: [Scorecard.Row] = []
        for e in o.engines {
            let make: () -> LiveDiarizing
            switch e.name {
            case "nemotron3":
                let dir = o.models.appendingPathComponent("live-speakers-nemotron3", isDirectory: true)
                let preset = e.variant ?? LiveSpeakerModel3.defaultPreset
                guard let model = LiveSpeakerModel3(in: dir, preset: preset) else { throw LabError.usage("No Nemotron 3 preset \(preset).") }
                if !model.isInstalled {
                    print("[lab] downloading Nemotron 3 (\(preset)) into \(dir.path)")
                    try await model.download { _ in }
                }
                let models = try model.load()
                make = { Nemotron3Stream(models: models, config: model.config) }
            default:
                let dir = o.models.appendingPathComponent("live-speakers", isDirectory: true)
                guard LiveSpeakerModel.isInstalled(in: dir) else { throw LabError.missing("No Sortformer model in \(dir.path).") }
                var config = LiveSpeakerModel.config
                if o.params["palettized"] == "1" { config.precision = .palettized }
                let models = try LiveSpeakerModel.load(from: dir)
                make = { SortformerStream(models: models, config: config) }
            }
            for m in meetings {
                guard let truth = m.truth else { throw LabError.usage("live-speakers runs on the synthetic set.") }
                let audio = try SynthDSP.readAudio(m.system)
                let diarizer = make()
                let (run, wall, cpu, peak) = await Usage.measure { LiveScoring.runA(audio, diarizer: diarizer) }
                let s = LiveScoring.score(run, truth: truth, name: m.name)
                print("[lab] \(e.label) " + s.description)
                rows.append(Scorecard.Row(meeting: m.name, engine: e.label, wordsLost: nil, lostInOverlaps: nil,
                                          rightSpeaker: s.accuracy, wallSeconds: wall, cpuSeconds: cpu, peakMB: peak,
                                          extra: ["voices": Double(s.speakers), "faces": Double(s.faces), "spurious": Double(s.spurious),
                                                  "merged": Double(s.merged.count), "switch s": s.medianSwitch ?? .nan,
                                                  "s per s": s.realTime]))
            }
        }
        return rows
    }
}

import EarlAudio
import EarlCore
import Foundation

/// What the pipeline gives back for a meeting.
package struct PipelineOutput {
    package var turns: [Turn]
    package var language: String?
    // R2-2
    package var speakers: [Speaker] = []
    package var speakerModel: String?
    package var diarizationSeconds: Double?
    package var speakerNote: String?
    // R2-4: nil when the echo gate didn't run.
    package var echoRemovedSeconds: Double?

    package init(turns: [Turn], language: String?, speakers: [Speaker] = [], speakerModel: String? = nil,
                 diarizationSeconds: Double? = nil, speakerNote: String? = nil, echoRemovedSeconds: Double? = nil) {
        self.turns = turns
        self.language = language
        self.speakers = speakers
        self.speakerModel = speakerModel
        self.diarizationSeconds = diarizationSeconds
        self.speakerNote = speakerNote
        self.echoRemovedSeconds = echoRemovedSeconds
    }
}

/// Transcribes a meeting folder's two audio tracks with any recognizer and
/// merges them into speaker turns: echo removal, speaker separation running
/// alongside recognition, cleanup, and numbering of the voices.
package struct Pipeline {
    package var recognizer: any SpeechRecognizer
    /// R2-2: tells voices apart on the call audio (and the mic, if asked). `nil` means off.
    package var separator: (any SpeakerSeparator)?
    package var language: String
    /// The vocabulary as a sentence (R1-3, Q-1). `nil` means none.
    package var prompt: String?
    /// Q-1: the terms `prompt` was built from, kept alongside it instead of
    /// re-parsed from the sentence. Tokenised, for echo detection and label
    /// stripping.
    package var promptTerms: [String] = []
    package var separateMic = false
    /// R2-4: whether the call played on speakers. false (headphones) skips the echo gate.
    package var usedSpeakers: Bool?

    package init(recognizer: any SpeechRecognizer, separator: (any SpeakerSeparator)?, language: String) {
        self.recognizer = recognizer
        self.separator = separator
        self.language = language
    }

    private static let tracks = [("system", "Them"), ("mic", "Me")]

    package func transcribe(folder: URL, onEvent: @escaping @MainActor (PipelineEvent) -> Void) async throws -> PipelineOutput {
        let fm = FileManager.default
        guard recognizer.isReady else { throw PipelineError.message(recognizer.notReadyMessage) }
        let log = folder.appendingPathComponent("whisper.log")
        // Q-1: from the terms, not the sentence — "talk", "about" etc. aren't
        // vocabulary and shouldn't count towards an echo or an invented label.
        let promptWords = VocabularyPrompt.words(in: promptTerms.joined(separator: ", "))

        // Recognizers want 16 kHz mono 16-bit; that's also ~6x smaller than the raw capture.
        for (track, _) in Self.tracks {
            let raw = folder.appendingPathComponent("\(track).wav")
            let pcm = folder.appendingPathComponent("\(track)-16k.wav")
            if fm.fileExists(atPath: raw.path) {
                try await ProcessRunner.run("/usr/bin/afconvert",
                                            ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", raw.path, pcm.path], log: log)
                try? fm.removeItem(at: raw)
            }
        }

        let present = Self.tracks.filter { fm.fileExists(atPath: folder.appendingPathComponent("\($0.0)-16k.wav").path) }
        guard !present.isEmpty else {
            throw PipelineError.message("No audio found for this meeting.")
        }

        // R2-4: without headphones the mic hears the call too. Transcribe a
        // copy of the mic with the echo muted; mic-16k.wav stays as recorded
        // for playback.
        let echo = try await removeEcho(folder: folder, log: log, onEvent: onEvent)
        defer { if let cleaned = echo?.result?.cleaned { try? fm.removeItem(at: cleaned) } }

        // Once for both tracks (Parakeet loads its model here).
        try await recognizer.prepare(log: log)

        var segments: [Turn] = []
        var detectedLanguage: String?
        var voices: [String: (track: String, embedding: [Float], seconds: Double)] = [:]
        var diarizationSeconds: Double?
        var speakerNote: String?
        for (index, (track, speaker)) in present.enumerated() {
            await onEvent(.track(speaker: speaker, index: index, count: present.count))
            let pcm = speaker == "Me" ? echo?.result?.cleaned ?? folder.appendingPathComponent("\(track)-16k.wav")
                : folder.appendingPathComponent("\(track)-16k.wav")
            var wanted = speaker == "Them" || separateMic ? separator : nil
            // V-1: a call track of pure silence was never captured; say so
            // instead of "No speech detected" from the speaker model.
            if speaker == "Them", SilentTrack.isSilent(pcm) == true {
                LogFile(log).write("Call audio is silent: nothing was captured from the call.")
                speakerNote = SilentTrack.note
                wanted = nil
            }
            // An engine that finds speakers itself stands in for the separator.
            let ownSpeakers = wanted != nil && recognizer.traits.findsSpeakers
            if !ownSpeakers, let d = wanted, !d.isReady {
                LogFile(log).write("Speaker model not downloaded; voices on \(speaker) not separated.")
                speakerNote = "Not separated: the speaker model isn't downloaded."
                wanted = nil
            }
            let separator = ownSpeakers ? nil : wanted
            // Q-1: word-level timing isn't just for diarization any more —
            // without it, an undiarized "Me" segment can run for minutes (VAD
            // hands whisper the whole quiet-free stretch) and `buildTurns`
            // stamps all of it at the start, cutting the other side's
            // sentences in half.
            let wordLevel = wanted != nil || speaker == "Me" || recognizer.traits.alwaysWordLevel
            // Diarization runs on the Neural Engine alongside whisper on the GPU;
            // on an hour of audio that took 136 s instead of 200 s one after the other.
            async let diarized: (result: Result<Diarization, Error>, seconds: Double)? = {
                guard let separator else { return nil }
                let started = Date()
                do {
                    return (.success(try await separator.separate(pcm)), Date().timeIntervalSince(started))
                } catch {
                    return (.failure(error), Date().timeIntervalSince(started))
                }
            }()

            let context = RecognitionContext(folder: folder, language: language, prompt: prompt, promptWords: promptWords, log: log)
            let recognized = try await recognizer.recognize(pcm, track: track, speaker: speaker, wordLevel: wordLevel,
                                                            context: context, onEvent: onEvent)
            let parsed: (turns: [Turn], language: String?)
            if wanted != nil {
                let words = recognized
                parsed = (words.phrases.map(\.turn), words.language)
                await onEvent(.diarizing(speaker: speaker))
                let (outcome, seconds): (Result<Diarization, Error>, Double) = ownSpeakers
                    ? (recognized.speakers.map { .success($0) } ?? .failure(PipelineError.message("\(recognizer.name) returned no speakers.")), 0)
                    : await diarized!
                do {
                    let result = try outcome.get()
                    diarizationSeconds = (diarizationSeconds ?? 0) + seconds
                    var trackTurns: [Turn] = []
                    for (turn, voice) in SpeakerAssignment.assign(words.phrases, to: result) {
                        var turn = turn
                        turn.speakerID = voice.map { "\(track)#\($0)" }
                        trackTurns.append(turn)
                    }
                    segments += TranscriptCleanup.clean(trackTurns) // Q-1
                    for v in result.speakers {
                        voices["\(track)#\(v.index)"] = (speaker, v.embedding, v.seconds)
                    }
                } catch {
                    try Task.checkCancellation()
                    // Carry on with one "Them"; the meeting still completes.
                    LogFile(log).write("Telling voices apart failed: \(error.localizedDescription)")
                    speakerNote = "Couldn't tell voices apart: \(error.localizedDescription)"
                    segments += TranscriptCleanup.clean(parsed.turns) // Q-1
                }
            } else {
                // Word-level phrases or whole segments, as the recognizer gave them.
                parsed = (recognized.phrases.map(\.turn), recognized.language)
                segments += TranscriptCleanup.clean(parsed.turns) // Q-1
            }
            // Prefer the language of the call audio; the mic track may be mostly silence.
            if detectedLanguage == nil, !parsed.turns.isEmpty { detectedLanguage = parsed.language }
            if let lang = parsed.language { await onEvent(.language(lang)) }
        }

        let lang = language == "auto" ? detectedLanguage : language
        let turns = Self.buildTurns(from: segments, youSpans: echo?.result?.youSpans)
        let numbered = SpeakerAssignment.number(turns, voices: voices)
        return PipelineOutput(turns: numbered.turns, language: lang, speakers: numbered.speakers,
                      speakerModel: diarizationSeconds == nil ? nil
                          : recognizer.traits.findsSpeakers ? recognizer.name : separator?.name,
                      diarizationSeconds: diarizationSeconds, speakerNote: speakerNote,
                      echoRemovedSeconds: echo.map { $0.result?.removedSeconds ?? 0 })
    }

    /// Runs R2-4's echo gate when both tracks exist and the call wasn't on
    /// headphones. nil when it didn't run; a nil result when it found no echo.
    private func removeEcho(folder: URL, log: URL,
                            onEvent: @escaping @MainActor (PipelineEvent) -> Void) async throws -> (result: EchoFilter.Result?, analysis: EchoFilter.Analysis)? {
        let mic = folder.appendingPathComponent("mic-16k.wav"), system = folder.appendingPathComponent("system-16k.wav")
        guard usedSpeakers != false, FileManager.default.fileExists(atPath: mic.path),
              FileManager.default.fileExists(atPath: system.path) else { return nil }
        await onEvent(.removingEcho)
        let started = Date()
        do {
            let (result, analysis) = try await Task.detached(priority: .userInitiated) {
                try EchoFilter.cleanAndAnalyze(mic: mic, system: system)
            }.value
            try Task.checkCancellation()
            guard let analysis else { return nil }
            LogFile(log).write(String(format: "Echo gate: %@, delay %.0f ms, correlation %.2f, muted %.0f s of mic audio in %.1f s.",
                                      analysis.detected ? "echo found" : "no echo", analysis.delayMs, analysis.correlation,
                                      result?.removedSeconds ?? 0, Date().timeIntervalSince(started)))
            return (result, analysis)
        } catch {
            try Task.checkCancellation()
            // Carry on with the original mic; the text filter still catches the worst.
            LogFile(log).write("Echo gate failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Live output on a diarized track comes one word at a time; join words
    /// into the previous line until a sentence ends or the speaker pauses.
    /// Whole segments (more than one word) are shown as they come.
    package static func appendLive(_ turn: Turn, to turns: inout [Turn]) {
        if !turn.text.contains(" "), var last = turns.last, last.speaker == turn.speaker, turn.start - last.end < 1,
           let end = last.text.last, !".?!".contains(end), last.text.count < 200 {
            last.text += (turn.text.first?.isPunctuation == true ? "" : " ") + turn.text
            last.end = max(last.end, turn.end)
            turns[turns.count - 1] = last
        } else {
            turns.append(turn)
        }
    }

    /// `youSpans`: where R2-4's echo gate heard you on the mic; nil when it didn't run.
    package static func buildTurns(from segments: [Turn], youSpans: [ClosedRange<Double>]? = nil) -> [Turn] {
        // Without headphones the mic also picks up the other people. Drop "Me"
        // segments that repeat what "Them" said at the same time (R2-4).
        let deduped = EchoFilter.dropEchoedSegments(segments, youSpans: youSpans)

        var turns: [Turn] = []
        for seg in deduped.sorted(by: { $0.start < $1.start }) {
            if var last = turns.last, last.speaker == seg.speaker, last.speakerID == seg.speakerID,
               seg.start - last.end < 4, last.text.count + seg.text.count < 1200 {
                last.text += " " + seg.text
                last.end = max(last.end, seg.end)
                turns[turns.count - 1] = last
            } else {
                turns.append(seg)
            }
        }
        return turns
    }
}

import AVFoundation
import EarlCore
import EarlFluid
import EarlLLM
import EarlStages
import EarlTestKit
import Foundation

/// R2-3, moved from SpeakerNamesEvalTests (E-1): a realistic meeting's call
/// track transcribed and separated as the app does it, with the true name
/// behind each voice it found. Kept in the bench's scratch folder.
struct NamesCase {
    var seed: UInt64
    var meeting: Meeting
    var truth: SyntheticTruth
    /// Found speaker ID → true name, by the words it covers.
    var names: [String: String]

    struct Tally { var named = 0, correct = 0, eligible = 0 }

    static func matches(_ guess: String, _ truth: String) -> Bool {
        guess.split(separator: " ").first.map { $0.lowercased() == truth.lowercased() } ?? false
    }

    func score(_ guesses: [String: SpeakerNameGuesser.Guess]) -> Tally {
        let candidates = SpeakerNameGuesser.candidates(in: meeting)
        var t = Tally()
        t.eligible = candidates.filter { names[$0.id] != nil }.count
        t.named = guesses.count
        t.correct = guesses.filter { id, g in names[id].map { Self.matches(g.name, $0) } ?? false }.count
        return t
    }

    /// Generates and transcribes a meeting, or reads it back.
    static func load(seed: UInt64, minutes: Double, recognizer: any SpeechRecognizer,
                     separator: PyannoteSeparator) async throws -> NamesCase {
        let root = Sets.scratch.appendingPathComponent("names", isDirectory: true)
        let dir = root.appendingPathComponent("realistic-\(seed)-\(Int(minutes))min")
        let store = MeetingStore(root: root)
        let transcript = dir.appendingPathComponent("transcript.json")
        if !FileManager.default.fileExists(atPath: transcript.path) {
            try? FileManager.default.removeItem(at: dir)
            try SyntheticMeeting.make(preset: .realistic, seed: seed, minutes: minutes, in: dir)
            // Only the call track, separated like the app does it.
            let meeting = LabMeeting(name: "realistic-\(seed)", folder: dir)
            let work = try Sets.workCopy(of: meeting, tracks: ["system-16k.wav"])
            defer { try? FileManager.default.removeItem(at: work) }
            var pipeline = Pipeline(recognizer: recognizer, separator: separator, language: "auto")
            pipeline.separateMic = false
            let output = try await pipeline.transcribe(folder: work) { _ in }
            try store.saveTranscript(output.turns, in: dir)
            try store.saveSpeakers(output.speakers, in: dir, textOnly: false)
        }
        let truth = try SyntheticTruth.load(dir.appendingPathComponent("truth.json"))
        let turns = try JSONDecoder().decode([Turn].self, from: Data(contentsOf: transcript))
        let speakers = store.loadSpeakers(in: dir)
        let meeting = Meeting(id: "eval", folder: dir, info: MeetingInfo(
            title: "Eval", titleIsDefault: true, startedAt: Date(), duration: truth.duration, status: .done),
            turns: turns, summary: "", files: [], speakers: speakers)
        var themTruth = truth
        themTruth.utterances = truth.utterances.filter { $0.track == "Them" }
        themTruth.overlaps = SyntheticTruth.overlaps(of: themTruth.utterances)
        let mapping = SyntheticScore.score(truth: themTruth, segments: Steps.segments(turns, unassigned: "none")).mapping
        var names: [String: String] = [:]
        for s in speakers { if let v = mapping["\(s.track)/\(s.id)"], let name = truth.speaker(v)?.name { names[s.id] = name } }
        return NamesCase(seed: seed, meeting: meeting, truth: truth, names: names)
    }

    /// Voice prints of the two halves of the call, separated on their own (the
    /// same person saying different things), against different people.
    func voicePrints(_ separator: PyannoteSeparator) async throws -> (same: [Float], different: [Float]) {
        let audio = meeting.folder.appendingPathComponent("system-16k.wav")
        guard FileManager.default.fileExists(atPath: audio.path) else { return ([], []) }
        let file = try AVAudioFile(forReading: audio, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        let half = samples.count / 2
        let offset = Double(half) / 16000
        var halves: [URL] = []
        for (k, part) in [samples[..<half], samples[half...]].enumerated() {
            let url = meeting.folder.appendingPathComponent("half\(k).wav")
            try SynthDSP.writeWAV(Array(part), to: url)
            halves.append(url)
        }
        defer { for url in halves { try? FileManager.default.removeItem(at: url) } }
        let runs = [try await separator.run(audio: halves[0]), try await separator.run(audio: halves[1])]
        let remote = truth.utterances.filter { $0.track == "Them" }
        func owner(_ d: Diarization, _ index: Int, shift: Double) -> String? {
            var cover: [String: Double] = [:]
            for seg in d.segments where seg.speaker == index {
                for u in remote {
                    let o = min(seg.end + shift, u.end) - max(seg.start + shift, u.start)
                    if o > 0 { cover[u.speaker, default: 0] += o }
                }
            }
            return cover.max { $0.value < $1.value }?.key
        }
        var same: [Float] = [], different: [Float] = []
        let x = runs[0].speakers.map { (owner(runs[0], $0.index, shift: 0), $0.embedding) }
        let y = runs[1].speakers.map { (owner(runs[1], $0.index, shift: offset), $0.embedding) }
        for (ox, ex) in x {
            for (oy, ey) in y where ox != nil && oy != nil && !ex.isEmpty && !ey.isEmpty {
                let s = SpeakerEdit.cosine(ex, ey)
                if ox == oy { same.append(s) } else { different.append(s) }
            }
        }
        return (same, different)
    }
}

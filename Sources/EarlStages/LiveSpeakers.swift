import EarlAudio
import EarlCore
import Foundation

// R2-5: live speaker tracking for the recording screen's stage: a streaming
// diarizer's voice slots become faces and turns. The diarizer itself is an
// adapter (SortformerStream in EarlFluid).

// MARK: - Streaming diarization

/// Speaker activity from a streaming diarizer: one probability per voice slot
/// and frame.
package struct LiveFrames {
    /// Seconds of the first finalized frame from the start of the stream.
    package var start: Double = 0
    package var finalized: [[Float]] = []
    /// The newest frame, finalized or not: who talks right now.
    package var latest: [Float]?

    package init(start: Double = 0, finalized: [[Float]] = [], latest: [Float]? = nil) {
        self.start = start
        self.finalized = finalized
        self.latest = latest
    }
}

package protocol LiveDiarizing: AnyObject {
    var frameSeconds: Double { get }
    /// Takes 16 kHz audio and returns whatever frames it completed.
    func feed(_ samples: [Float]) throws -> LiveFrames
}

// MARK: - Faces

package struct LiveSegment: Codable, Equatable {
    package var start: Double
    package var end: Double

    package init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

/// Turns the diarizer's voice slots into faces: a slot gets a face once it
/// has talked 1.5 s, and loses it again if it talked under 3 s in its first
/// 30 s (a cough, a laugh, a bit of echo). Faces keep their number for the
/// whole recording, so each keeps its accessory.
package struct LiveFaces {
    package struct Config {
        package var threshold: Float = 0.5
        package var confirmSeconds: Double = 1.5
        package var minTalk: Double = 3.0
        package var pruneAfter: Double = 30.0

        package init(threshold: Float = 0.5, confirmSeconds: Double = 1.5, minTalk: Double = 3.0, pruneAfter: Double = 30.0) {
            self.threshold = threshold
            self.confirmSeconds = confirmSeconds
            self.minTalk = minTalk
            self.pruneAfter = pruneAfter
        }
    }

    package struct Face: Equatable {
        package var slot: Int
        /// The voice's number on the stage (0-based).
        package var index: Int
        package var talk: Double
        package var confirmedAt: Double
        package var segments: [LiveSegment]

        package init(slot: Int, index: Int, talk: Double, confirmedAt: Double, segments: [LiveSegment]) {
            self.slot = slot
            self.index = index
            self.talk = talk
            self.confirmedAt = confirmedAt
            self.segments = segments
        }
    }

    package var config = Config()
    package private(set) var faces: [Face] = []
    private var pending: [Int: (talk: Double, segments: [LiveSegment])] = [:]
    package private(set) var activeSlot: Int?
    private var nextIndex = 0

    package init(config: Config = Config()) { self.config = config }

    /// The face of the voice talking now, or last.
    package var activeFace: Int? { faces.first { $0.slot == activeSlot }?.index }

    /// Adds one finalized frame of slot probabilities.
    package mutating func add(_ probabilities: [Float], at start: Double, duration: Double) {
        let end = start + duration
        for (slot, p) in probabilities.enumerated() where p > config.threshold {
            if let i = faces.firstIndex(where: { $0.slot == slot }) {
                faces[i].talk += duration
                Self.extend(&faces[i].segments, start, end)
                continue
            }
            var entry = pending[slot] ?? (0, [])
            entry.talk += duration
            Self.extend(&entry.segments, start, end)
            if entry.talk >= config.confirmSeconds {
                faces.append(Face(slot: slot, index: nextIndex, talk: entry.talk, confirmedAt: end, segments: entry.segments))
                nextIndex += 1
                pending[slot] = nil
            } else {
                pending[slot] = entry
            }
        }
    }

    /// The newest frame: its loudest slot above the threshold holds the floor.
    package mutating func setLatest(_ probabilities: [Float]) {
        guard let best = probabilities.indices.max(by: { probabilities[$0] < probabilities[$1] }),
              probabilities[best] > config.threshold else { return }
        activeSlot = best
    }

    /// Drops faces that hardly talked; their slot can earn a new face later.
    package mutating func prune(at time: Double) {
        faces.removeAll { time - $0.confirmedAt > config.pruneAfter && $0.talk < config.minTalk }
    }

    private static func extend(_ segments: inout [LiveSegment], _ start: Double, _ end: Double) {
        if let last = segments.last, start - last.end < 0.25 {
            segments[segments.count - 1].end = end
        } else {
            segments.append(LiveSegment(start: start, end: end))
        }
    }
}

// MARK: - Tracker

/// Follows who is talking on the call audio and whether you are talking on
/// the microphone. Not thread-safe: the stage runs it on its own queue, and
/// the evaluation calls it directly.
package final class LiveSpeakerTracker {
    /// The streaming model, once loaded. Without it there's one "Them" voice.
    package var diarizer: LiveDiarizing? { didSet { modelStart = time } }
    /// Where the model's stream starts on the call audio's clock: it loads
    /// while recording runs.
    private var modelStart: Double = 0
    package private(set) var faces: LiveFaces

    private var systemLevels: [Float] = []
    private var micLevels: [Float] = []
    private var systemRemainder: [Float] = []
    private var micRemainder: [Float] = []
    private var systemFloor: Float = -70
    private var micFloor: Float = -70

    /// Seconds of call audio processed.
    package private(set) var time: Double = 0
    private var lastSystemSpeech: Double = -10
    private var lastMicSpeech: Double = -10
    private var echoUntil: Double = -10
    package private(set) var remoteTalk: Double = 0
    package private(set) var meTalk: Double = 0
    /// Time spent in the model, for the log.
    package private(set) var modelSeconds: Double = 0
    package private(set) var lastError: String?

    private static let historyFrames = 600 // 6 s of 10 ms frames

    package init(diarizer: LiveDiarizing? = nil, faces: LiveFaces.Config = .init()) {
        self.diarizer = diarizer
        self.faces = LiveFaces(config: faces)
    }

    /// Whether the call audio has speech now (with a short hangover between words).
    package var remoteTalking: Bool { time - lastSystemSpeech < 0.35 }
    /// The mic is mostly hearing the call through the speakers.
    package var micIsEcho: Bool { time < echoUntil }
    package var meTalking: Bool { time - lastMicSpeech < 0.35 && !micIsEcho }

    /// Feeds new 16 kHz audio from both tracks. Either may be empty.
    package func process(system newSystem: [Float], mic newMic: [Float]) {
        if !newSystem.isEmpty {
            systemRemainder += newSystem
            let whole = systemRemainder.count / LiveAudio.frameSamples * LiveAudio.frameSamples
            for db in LiveAudio.frameLevels(systemRemainder[..<whole]) {
                time += LiveAudio.frameSeconds
                systemLevels.append(db)
                if Self.isSpeech(db, floor: &systemFloor, gate: -52) {
                    lastSystemSpeech = time
                    remoteTalk += LiveAudio.frameSeconds
                }
            }
            systemRemainder.removeFirst(whole)
            trim(&systemLevels)
            runModel(newSystem)
        }
        if !newMic.isEmpty {
            micRemainder += newMic
            let whole = micRemainder.count / LiveAudio.frameSamples * LiveAudio.frameSamples
            for db in LiveAudio.frameLevels(micRemainder[..<whole]) {
                micLevels.append(db)
                if Self.isSpeech(db, floor: &micFloor, gate: -50) {
                    lastMicSpeech = time
                    if !micIsEcho { meTalk += LiveAudio.frameSeconds }
                }
            }
            micRemainder.removeFirst(whole)
            trim(&micLevels)
        }
        if EchoCheck.isEcho(mic: micLevels, system: systemLevels) { echoUntil = time + 0.5 }
    }

    private func runModel(_ samples: [Float]) {
        guard let diarizer else { return }
        let started = Date()
        do {
            let frames = try diarizer.feed(samples)
            for (k, p) in frames.finalized.enumerated() {
                faces.add(p, at: modelStart + frames.start + Double(k) * diarizer.frameSeconds,
                          duration: diarizer.frameSeconds)
            }
            if let latest = frames.latest { faces.setLatest(latest) }
            if !frames.finalized.isEmpty { faces.prune(at: time) }
        } catch {
            // Keep recording and fall back to one "Them" face.
            lastError = error.localizedDescription
            self.diarizer = nil
        }
        modelSeconds += Date().timeIntervalSince(started)
    }

    /// Frames well above the noise floor, which follows the quietest recent
    /// frames: down fast, up at 1 dB/s.
    private static func isSpeech(_ db: Float, floor: inout Float, gate: Float) -> Bool {
        floor = db < floor ? max(db, floor - 1) : floor + 0.01
        floor = max(floor, -90)
        return db > max(floor + 10, gate)
    }

    private func trim(_ a: inout [Float]) {
        if a.count > Self.historyFrames + 200 { a.removeFirst(a.count - Self.historyFrames) }
    }

    /// The call-audio faces for the stage: one "Them" until two voices are
    /// told apart, then one per voice.
    package func remoteFaces() -> [LiveFace] {
        let all = faces.faces.sorted { $0.index < $1.index }
        let talking = remoteTalking
        guard all.count >= 2 else {
            return [LiveFace(voice: all.first?.index ?? 0, label: "Them", seconds: remoteTalk, isActive: talking)]
        }
        let active = faces.activeFace
        return all.map { f in
            LiveFace(voice: f.index, label: "Speaker \(f.index + 1)", seconds: f.talk, isActive: talking && f.index == active)
        }
    }

    /// The voice getting the call audio's level now: the active face, or the only one.
    package var mouthVoice: Int? {
        let all = faces.faces
        if all.count < 2 { return all.first?.index ?? 0 }
        return faces.activeFace
    }
}


// MARK: - State for the UI

/// One face on the stage.
package struct LiveFace: Identifiable, Equatable {
    /// The voice's number (0-based); picks the accessory. -1 is you.
    package var voice: Int
    package var label: String
    package var seconds: Double
    package var isActive: Bool
    package var id: Int { voice }
    package var isMe: Bool { voice < 0 }

    package init(voice: Int, label: String, seconds: Double, isActive: Bool) {
        self.voice = voice
        self.label = label
        self.seconds = seconds
        self.isActive = isActive
    }
}

/// What the stage reads, published by the tracker's queue.
package struct LiveSnapshot: Equatable {
    package var faces: [LiveFace] = [LiveFace(voice: 0, label: "Them", seconds: 0, isActive: false)]
    package var meSeconds: Double = 0
    package var meTalking: Bool = false
    /// Your mic is hearing the call, so your face keeps still.
    package var micIsEcho: Bool = false
    package var mouthVoice: Int? = 0
    /// U-4: the latest turns, oldest first, for the chat band.
    package var turns: [LiveTurn] = []
    /// U-4: the newest turn's voice is still talking.
    package var turnOpen: Bool = false

    package init(faces: [LiveFace] = [LiveFace(voice: 0, label: "Them", seconds: 0, isActive: false)], meSeconds: Double = 0, meTalking: Bool = false, micIsEcho: Bool = false, mouthVoice: Int? = 0, turns: [LiveTurn] = [], turnOpen: Bool = false) {
        self.faces = faces
        self.meSeconds = meSeconds
        self.meTalking = meTalking
        self.micIsEcho = micIsEcho
        self.mouthVoice = mouthVoice
        self.turns = turns
        self.turnOpen = turnOpen
    }
}

// MARK: - Turn history (U-4)

/// One stretch of one voice talking, for the recording screen's chat band.
/// Live shows who talks and for how long, never what is said.
package struct LiveTurn: Identifiable, Equatable {
    package var id: Int
    /// The voice's number, as on `LiveFace`; -1 is you.
    package var voice: Int
    /// Seconds of call audio.
    package var start: Double
    package var end: Double
    /// L-1: what was said, when the live transcript is on; empty otherwise.
    package var text = ""

    package var seconds: Double { end - start }
    package var isMe: Bool { voice < 0 }

    /// Dots in the bubble: one per 7 s of talk, at least one, at most twelve.
    package static func dots(for seconds: Double) -> Int {
        min(12, max(1, Int((seconds / 7).rounded(.up))))
    }

    package init(id: Int, voice: Int, start: Double, end: Double) {
        self.id = id
        self.voice = voice
        self.start = start
        self.end = end
    }
}

/// The last few turns, fed ten times a second with whoever talks. Pauses of
/// the same voice stay one turn; a blip too short to be a turn (a cough, an
/// "mm") is dropped once someone else talks. Bounded, so a two-hour call keeps
/// only the newest `limit` turns.
package struct LiveTurnHistory {
    package var limit: Int = 12
    /// A pause shorter than this, by the same voice, doesn't start a new turn.
    package var mergeGap: Double = 2.0
    /// Turns shorter than this don't show, and are dropped when someone else talks.
    package var minTurn: Double = 0.6

    package private(set) var turns: [LiveTurn] = []
    /// The newest turn's voice is talking right now.
    package private(set) var isOpen = false
    private var nextID = 0

    package init(limit: Int = 12, mergeGap: Double = 2.0, minTurn: Double = 0.6) {
        self.limit = limit
        self.mergeGap = mergeGap
        self.minTurn = minTurn
    }

    /// The turns to draw: a turn still under `minTurn` waits.
    package var shown: [LiveTurn] {
        guard let last = turns.last, last.seconds < minTurn else { return turns }
        return Array(turns.dropLast())
    }

    /// `talker` is the voice talking at `time` (-1 for you), or nil for silence.
    package mutating func update(talker: Int?, at time: Double) {
        guard let talker else {
            isOpen = false
            return
        }
        isOpen = true
        if extendLast(talker, to: time) { return }
        if let last = turns.last, last.seconds < minTurn {
            turns.removeLast()
            if extendLast(talker, to: time) { return }
        }
        turns.append(LiveTurn(id: nextID, voice: talker, start: time, end: time))
        nextID += 1
        if turns.count > limit { turns.removeFirst(turns.count - limit) }
    }

    private mutating func extendLast(_ talker: Int, to time: Double) -> Bool {
        guard let last = turns.last, last.voice == talker, time - last.end <= mergeGap else { return false }
        turns[turns.count - 1].end = max(last.end, time)
        return true
    }
}

// MARK: - After recording

/// A face from the live stage, saved as `live-speakers.json` so the offline
/// speakers can wear the same accessory.
package struct LiveVoice: Codable, Equatable {
    package var index: Int
    package var avatar: String
    package var seconds: Double
    /// When the face talked, in seconds of call audio.
    package var segments: [LiveSegment]

    package static let file = "live-speakers.json"

    package static func save(_ voices: [LiveVoice], in folder: URL) {
        guard !voices.isEmpty else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try? encoder.encode(voices).write(to: folder.appendingPathComponent(file), options: .atomic)
    }

    package static func load(in folder: URL) -> [LiveVoice] {
        (try? Data(contentsOf: folder.appendingPathComponent(file)))
            .flatMap { try? JSONDecoder().decode([LiveVoice].self, from: $0) } ?? []
    }

    /// Gives each call-audio speaker the accessory of the live face that
    /// talked over the same stretches of their turns, one face per speaker,
    /// the biggest overlaps first. At least a second of overlap is needed.
    package static func assignAvatars(_ speakers: [EarlCore.Speaker], turns: [Turn], from voices: [LiveVoice],
                              minimum: Double = 1) -> [EarlCore.Speaker] {
        var overlap: [String: [Int: Double]] = [:]
        for turn in turns where !turn.isMe {
            guard let id = turn.speakerID else { continue }
            for (j, v) in voices.enumerated() {
                let o = v.segments.reduce(0.0) { $0 + max(0, min($1.end, turn.end) - max($1.start, turn.start)) }
                if o > 0 { overlap[id, default: [:]][j, default: 0] += o }
            }
        }
        let pairs = overlap.flatMap { id, byVoice in byVoice.map { (id: id, voice: $0.key, seconds: $0.value) } }
            .sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
        var out = speakers
        var usedSpeakers = Set<String>(), usedVoices = Set<Int>()
        for p in pairs where p.seconds >= minimum && !usedSpeakers.contains(p.id) && !usedVoices.contains(p.voice) {
            guard let i = out.firstIndex(where: { $0.id == p.id && $0.track == "Them" }) else { continue }
            out[i].avatar = voices[p.voice].avatar
            usedSpeakers.insert(p.id)
            usedVoices.insert(p.voice)
        }
        return out
    }

    /// `speakers` with avatars from the meeting's live faces, if it has any.
    package static func withAvatars(_ speakers: [EarlCore.Speaker], turns: [Turn], in folder: URL) -> [EarlCore.Speaker] {
        let voices = load(in: folder)
        return voices.isEmpty ? speakers : assignAvatars(speakers, turns: turns, from: voices)
    }

    package init(index: Int, avatar: String, seconds: Double, segments: [LiveSegment]) {
        self.index = index
        self.avatar = avatar
        self.seconds = seconds
        self.segments = segments
    }
}


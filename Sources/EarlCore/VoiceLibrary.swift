import Foundation

/// One remembered person: a few voice prints from meetings where you named them.
package struct Voice: Codable, Hashable, Identifiable {
    package var id: UUID
    package var name: String
    package var email: String?
    /// Voice prints (R2-2 embeddings), oldest first.
    package var samples: [[Float]]
    /// Where each sample came from, as "meetingID/speakerID", in step with
    /// `samples`: renaming or clearing that speaker takes its sample back.
    package var sources: [String]
    /// When the voice was last learned or recognised.
    package var updatedAt: Date
    /// Meetings in which you named this person.
    package var meetings: Int

    package init(id: UUID = UUID(), name: String, email: String? = nil, samples: [[Float]] = [], sources: [String] = [],
         updatedAt: Date = Date(), meetings: Int = 0) {
        self.id = id
        self.name = name
        self.email = email
        self.samples = samples
        self.sources = sources
        self.updatedAt = updatedAt
        self.meetings = meetings
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        email = try c.decodeIfPresent(String.self, forKey: .email)
        samples = try c.decode([[Float]].self, forKey: .samples)
        sources = try c.decodeIfPresent([String].self, forKey: .sources) ?? []
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        meetings = try c.decode(Int.self, forKey: .meetings)
    }
}

/// The voices and the rules for learning and recognising them, on plain values
/// so they can be tested.
package struct VoiceLibrary: Equatable {
    package var voices: [Voice] = []

    /// Keeps the newest few prints: enough to cover a cold or a bad
    /// microphone, few enough that an old mistake washes out.
    package static let maxSamples = 10
    /// Voice prints from less talk time than this are too noisy to learn from.
    package static let minLearnSeconds = 20.0
    /// Voices with less talk time than this aren't matched (see `threshold`).
    package static let minMatchSeconds = 10.0

    /// Similarity needed to name a voice, on the maximum over a voice's
    /// samples. Calibrated on 12 synthetic meetings (`tools/lab.sh voices`):
    /// the same `say` voice in a later meeting scored ≥ 0.95, pitch- or
    /// speed-shifted 0.65–0.97; other people ≤ 0.62, except Karen against
    /// Samantha, the pair R2-2 confuses, at up to 0.67. 0.75 named 85 % of
    /// known people (all unshifted ones) and nobody wrongly.
    package static let strictThreshold: Float = 0.75
    /// When the voice's name or email is among the meeting's attendees, a
    /// person who is expected anyway needs less: 92 % named, and still above
    /// the Karen/Samantha twin when Sarah is invited but absent (0.65 named
    /// Karen "Sarah" 3 times out of 44).
    package static let attendeeThreshold: Float = 0.70

    // MARK: Learning

    /// Adds `embedding` as a sample of `name`, creating the voice if needed.
    /// A sample from the same speaker in the same meeting replaces the old one.
    package mutating func learn(_ embedding: [Float], name: String, email: String? = nil, source: String, now: Date = Date()) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !embedding.isEmpty else { return }
        let meeting = Self.meetingID(of: source)
        guard let i = index(named: name) else {
            voices.append(Voice(name: name, email: email, samples: [embedding], sources: [source], updatedAt: now, meetings: 1))
            return
        }
        var v = voices[i]
        if let j = v.sources.firstIndex(of: source) {
            v.samples.remove(at: j)
            v.sources.remove(at: j)
        } else if !v.sources.contains(where: { Self.meetingID(of: $0) == meeting }) {
            v.meetings += 1
        }
        v.samples.append(embedding)
        v.sources.append(source)
        while v.samples.count > Self.maxSamples {
            v.samples.removeFirst()
            v.sources.removeFirst()
        }
        if v.email == nil { v.email = email }
        v.updatedAt = now
        voices[i] = v
    }

    /// Takes back the sample learned from `source` under `name`: the name was
    /// corrected or cleared. A voice left without samples is removed.
    package mutating func unlearn(name: String, source: String) {
        guard let i = index(named: name), let j = voices[i].sources.firstIndex(of: source) else { return }
        voices[i].samples.remove(at: j)
        voices[i].sources.remove(at: j)
        let meeting = Self.meetingID(of: source)
        if !voices[i].sources.contains(where: { Self.meetingID(of: $0) == meeting }) {
            voices[i].meetings = max(0, voices[i].meetings - 1)
        }
        if voices[i].samples.isEmpty { voices.remove(at: i) }
    }

    /// Learns from a meeting's speakers after you named some: every confirmed
    /// name with enough talk time, and takes back samples of names that were
    /// changed, cleared or merged away since `before`.
    package mutating func update(meetingID: String, before: [Speaker], after: [Speaker], attendees: [Attendee],
                         now: Date = Date()) {
        func confirmed(_ s: Speaker) -> String? {
            guard s.nameSource == .confirmed, let n = s.name, !n.isEmpty else { return nil }
            return n
        }
        for old in before {
            guard let oldName = confirmed(old) else { continue }
            let new = after.first { $0.id == old.id }
            if new.flatMap(confirmed)?.lowercased() != oldName.lowercased() {
                unlearn(name: oldName, source: "\(meetingID)/\(old.id)")
            }
        }
        for s in after where s.track == "Them" && s.seconds >= Self.minLearnSeconds {
            guard let name = confirmed(s) else { continue }
            let old = before.first { $0.id == s.id }
            // Unchanged speakers were learned when they were named (pass no
            // `before` to learn them all, as after consent).
            if let old, old.name == s.name, old.nameSource == .confirmed, old.embedding == s.embedding { continue }
            learn(s.embedding, name: name, email: Self.attendee(named: name, in: attendees)?.email,
                  source: "\(meetingID)/\(s.id)", now: now)
        }
    }

    // MARK: Recognising

    /// How alike `embedding` is to a voice: the best of its samples. On the
    /// calibration set this did as well as the mean of the samples for
    /// strangers and a little better for the hardest match (0.71 vs 0.69), and
    /// one sample from an unusual call can't drag the others down.
    package static func similarity(_ embedding: [Float], to voice: Voice) -> Float {
        voice.samples.map { SpeakerEdit.cosine(embedding, $0) }.max() ?? 0
    }

    /// The similarity `voice` needs in a meeting with these attendees.
    package static func threshold(for voice: Voice, attendees: [Attendee], strict: Float = strictThreshold,
                          invited: Float = attendeeThreshold) -> Float {
        attendees.contains { !$0.isMe && isSamePerson(voice, $0) } ? invited : strict
    }

    package struct Match: Equatable {
        package var speakerID: String
        package var voiceID: UUID
        package var score: Float

        package init(speakerID: String, voiceID: UUID, score: Float) {
            self.speakerID = speakerID
            self.voiceID = voiceID
            self.score = score
        }
    }

    /// Voices for the unnamed call speakers, one to one, most alike first.
    /// Names already in the meeting (carried over from before) aren't given twice.
    package func matches(for speakers: [Speaker], attendees: [Attendee], strict: Float = strictThreshold,
                 invited: Float = attendeeThreshold) -> [Match] {
        let taken = Set(speakers.compactMap { $0.name?.lowercased() })
        let candidates = speakers.filter {
            $0.track == "Them" && ($0.name ?? "").isEmpty && !$0.embedding.isEmpty && $0.seconds >= Self.minMatchSeconds
        }
        var pairs: [Match] = []
        for s in candidates {
            for v in voices where !taken.contains(v.name.lowercased()) {
                let score = Self.similarity(s.embedding, to: v)
                if score >= Self.threshold(for: v, attendees: attendees, strict: strict, invited: invited) {
                    pairs.append(Match(speakerID: s.id, voiceID: v.id, score: score))
                }
            }
        }
        return Self.assign(pairs)
    }

    /// Greedy one-to-one: the highest score first; each speaker and each voice is used once.
    package static func assign(_ pairs: [Match]) -> [Match] {
        var usedSpeakers = Set<String>(), usedVoices = Set<UUID>(), out: [Match] = []
        for p in pairs.sorted(by: { $0.score > $1.score })
        where !usedSpeakers.contains(p.speakerID) && !usedVoices.contains(p.voiceID) {
            usedSpeakers.insert(p.speakerID)
            usedVoices.insert(p.voiceID)
            out.append(p)
        }
        return out
    }

    /// Names the matched speakers, with `nameSource` "voice" and the number of
    /// meetings behind the voice as evidence.
    package func apply(_ matches: [Match], to speakers: [Speaker]) -> [Speaker] {
        matches.reduce(speakers) { speakers, m in
            guard let v = voices.first(where: { $0.id == m.voiceID }) else { return speakers }
            return SpeakerEdit.rename(speakers, id: m.speakerID, to: v.name, source: .voice,
                                      evidence: v.meetings == 1 ? "1 meeting" : "\(v.meetings) meetings")
        }
    }

    // MARK: Helpers

    package func index(named name: String) -> Int? {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        return voices.firstIndex { $0.name.lowercased() == key }
    }

    package static func meetingID(of source: String) -> String {
        source.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// Same email, the same full name, or a first name that fits ("Sarah" and "Sarah Miller").
    package static func isSamePerson(_ voice: Voice, _ attendee: Attendee) -> Bool {
        if let a = voice.email?.lowercased(), let b = attendee.email?.lowercased(), !a.isEmpty, a == b { return true }
        let v = voice.name.lowercased().split(separator: " ").map(String.init)
        let n = attendee.name.lowercased().split(separator: " ").map(String.init)
        guard let vf = v.first, let nf = n.first else { return false }
        if v == n { return true }
        return (v.count == 1 || n.count == 1) && vf == nf
    }

    package static func attendee(named name: String, in attendees: [Attendee]) -> Attendee? {
        attendees.first { !$0.isMe && isSamePerson(Voice(name: name), $0) }
    }

    package init(voices: [Voice] = []) {
        self.voices = voices
    }
}

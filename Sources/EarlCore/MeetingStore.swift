import Foundation

package enum MeetingStatus: String, Codable {
    case recording, transcribing, summarizing, done, failed
}

package struct MeetingInfo: Codable, Hashable {
    package var title: String
    /// True until the user renames the meeting or the summarizer suggests a title.
    package var titleIsDefault: Bool
    package var startedAt: Date
    package var duration: TimeInterval
    package var status: MeetingStatus
    package var error: String?

    // How the meeting was processed, shown in the Details tab.
    package var language: String?
    package var microphone: String?
    package var transcriptionModel: String?
    package var transcriptionSeconds: Double?
    package var summaryModel: String?
    package var summarySeconds: Double?
    package var summaryTokensPerSecond: Double?

    // R1-3 vocabulary: the terms Whisper was prompted with.
    package var vocabularyTerms: [String]?
    // R1-2 call detection: the call app in use when the recording started.
    package var callApp: String?
    package var callAppBundleID: String?
    // calendar (R2-1): the linked event, as it was when linked.
    package var calendarEventID: String?
    package var calendarTitle: String?
    package var organizer: String?
    package var attendees: [Attendee]?
    package var meetingURL: String?
    package var calendarStart: Date?
    package var calendarEnd: Date?
    // speakers (R2-2): voice separation on the call audio.
    package var speakerModel: String?
    package var speakerCount: Int?
    package var diarizationSeconds: Double?
    /// Why voices weren't separated, when they should have been.
    package var speakerNote: String?
    // speaker names (R2-3): a speaker was named or merged after the summary was written.
    package var namesChangedSinceSummary: Bool?
    // echo (R2-4): what played the call, and how much echo left the mic track.
    package var outputDevice: String?
    /// nil when the device didn't tell.
    package var usedSpeakers: Bool?
    /// 0 when the gate ran and found no echo; nil when it didn't run.
    package var echoRemovedSeconds: Double?
    // reliable notes (R2-7): the context the summary model ran with, and
    // whether Earl loaded it with that context.
    package var summaryContext: Int?
    package var summaryContextByEarl: Bool?
    // U-2: the front page's headline, from the notes ("HEADLINE:"). nil on
    // older meetings, which show their title instead.
    package var headline: String?
    // W-1: you said "Not now" to Earl's who's-who question on this meeting.
    package var whosWhoDismissed: Bool?
    // K-1: the shape the notes were written in (`MeetingKind`), and whether
    // you chose it (then the series' next meetings follow it).
    package var notesKind: String?
    package var notesKindByUser: Bool?

    package init(title: String, titleIsDefault: Bool, startedAt: Date, duration: TimeInterval, status: MeetingStatus, error: String? = nil, language: String? = nil, microphone: String? = nil, transcriptionModel: String? = nil, transcriptionSeconds: Double? = nil, summaryModel: String? = nil, summarySeconds: Double? = nil, summaryTokensPerSecond: Double? = nil, vocabularyTerms: [String]? = nil, callApp: String? = nil, callAppBundleID: String? = nil, calendarEventID: String? = nil, calendarTitle: String? = nil, organizer: String? = nil, attendees: [Attendee]? = nil, meetingURL: String? = nil, calendarStart: Date? = nil, calendarEnd: Date? = nil, speakerModel: String? = nil, speakerCount: Int? = nil, diarizationSeconds: Double? = nil, speakerNote: String? = nil, namesChangedSinceSummary: Bool? = nil, outputDevice: String? = nil, usedSpeakers: Bool? = nil, echoRemovedSeconds: Double? = nil, summaryContext: Int? = nil, summaryContextByEarl: Bool? = nil, headline: String? = nil, whosWhoDismissed: Bool? = nil, notesKind: String? = nil, notesKindByUser: Bool? = nil) {
        self.title = title
        self.titleIsDefault = titleIsDefault
        self.startedAt = startedAt
        self.duration = duration
        self.status = status
        self.error = error
        self.language = language
        self.microphone = microphone
        self.transcriptionModel = transcriptionModel
        self.transcriptionSeconds = transcriptionSeconds
        self.summaryModel = summaryModel
        self.summarySeconds = summarySeconds
        self.summaryTokensPerSecond = summaryTokensPerSecond
        self.vocabularyTerms = vocabularyTerms
        self.callApp = callApp
        self.callAppBundleID = callAppBundleID
        self.calendarEventID = calendarEventID
        self.calendarTitle = calendarTitle
        self.organizer = organizer
        self.attendees = attendees
        self.meetingURL = meetingURL
        self.calendarStart = calendarStart
        self.calendarEnd = calendarEnd
        self.speakerModel = speakerModel
        self.speakerCount = speakerCount
        self.diarizationSeconds = diarizationSeconds
        self.speakerNote = speakerNote
        self.namesChangedSinceSummary = namesChangedSinceSummary
        self.outputDevice = outputDevice
        self.usedSpeakers = usedSpeakers
        self.echoRemovedSeconds = echoRemovedSeconds
        self.summaryContext = summaryContext
        self.summaryContextByEarl = summaryContextByEarl
        self.headline = headline
        self.whosWhoDismissed = whosWhoDismissed
        self.notesKind = notesKind
        self.notesKindByUser = notesKindByUser
    }
}

/// One speaker turn in the transcript. Times are seconds from the start of the recording.
package struct Turn: Codable, Hashable, Identifiable {
    package var start: Double
    package var end: Double
    package var speaker: String
    package var text: String
    /// R2-2: the voice, e.g. "S1" (see speakers.json). nil when not separated.
    package var speakerID: String?

    package var id: String { "\(speaker)-\(start)" }
    package var isMe: Bool { speaker == "Me" }

    package init(start: Double, end: Double, speaker: String, text: String, speakerID: String? = nil) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
        self.speakerID = speakerID
    }
}

package struct MeetingFile: Hashable, Identifiable {
    package let name: String
    package let bytes: Int64
    package var id: String { name }

    package var isAudio: Bool { name.hasSuffix(".wav") }

    package var description: String {
        switch name {
        case "system.wav", "system-16k.wav": return "Audio of the other participants"
        case "mic.wav", "mic-16k.wav": return "Audio from your microphone"
        case "transcript.md": return "Summary and transcript, readable anywhere"
        case "summary.md": return "Summary"
        case "transcript.json": return "Transcript used by Earl"
        case "meeting.json": return "Title, times and models"
        case "whisper.log": return "Transcription log"
        case "whisper-system.json", "whisper-mic.json": return "Raw Whisper output"
        case "speakers.json": return "Voices found in the meeting"
        case "todos-done.json": return "Ticked to-dos, kept when summarizing again" // R3-2
        case "reminders.json": return "To-dos sent to Reminders" // R3-2
        case "questions.json": return "Questions you asked Earl" // S-3
        default: return ""
        }
    }

    package init(name: String, bytes: Int64) {
        self.name = name
        self.bytes = bytes
    }
}

package struct Meeting: Identifiable, Hashable {
    package let id: String
    package let folder: URL
    package var info: MeetingInfo
    package var turns: [Turn]
    package var summary: String
    package var files: [MeetingFile]
    package var speakers: [Speaker] = [] // R2-2
    /// D-4: meeting.json didn't decode (made by a newer Earl?). In memory only: Earl
    /// shows it as damaged and never writes to its folder.
    package var isUnreadable: Bool = false

    package var hasAudio: Bool { files.contains(where: \.isAudio) }
    package var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    package var audioBytes: Int64 { files.filter(\.isAudio).reduce(0) { $0 + $1.bytes } }
    package var durationText: String { Format.duration(info.duration) }

    /// Transcript as plain text, used as input for the summarizer.
    package var transcriptText: String {
        turns.map { "[\(Self.timestamp($0.start))] \(displayName(for: $0)): \($0.text)" }.joined(separator: "\n")
    }

    package var markdown: String {
        var out = "# \(info.title)\n\n_\(info.startedAt.formatted(date: .long, time: .shortened)) · \(durationText)_\n\n"
        if !summary.isEmpty { out += summary + "\n\n" }
        if !turns.isEmpty {
            out += "## Transcript\n\n"
            out += turns.map { "**[\(Self.timestamp($0.start))] \(displayName(for: $0)):** \($0.text)" }.joined(separator: "\n\n")
            out += "\n"
        }
        return out
    }

    package func matches(_ query: String) -> Bool {
        // Accents fold both ways: "prufung" (Ask's search words) finds "Prüfung".
        func has(_ s: String) -> Bool { s.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        return has(info.title) || has(summary) || turns.contains { has($0.text) }
            || speakers.contains { $0.name.map(has) ?? false } // R2-2
    }

    package static func timestamp(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%02d:%02d", s / 60, s % 60)
    }

    package init(id: String, folder: URL, info: MeetingInfo, turns: [Turn], summary: String, files: [MeetingFile], speakers: [Speaker] = [], isUnreadable: Bool = false) {
        self.id = id
        self.folder = folder
        self.info = info
        self.turns = turns
        self.summary = summary
        self.files = files
        self.speakers = speakers
        self.isUnreadable = isUnreadable
    }
}

/// Meetings live on disk as plain folders: `<root>/<yyyy-MM-dd_HHmmss>/` containing
/// meeting.json, transcript.json, transcript.md, summary.md and the audio files.
package struct MeetingStore {
    package let root: URL

    package static let audioFiles = ["system.wav", "mic.wav", "system-16k.wav", "mic-16k.wav"]

    private static let folderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        return f
    }()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    package func loadAll() -> [Meeting] {
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return dirs.compactMap(load).sorted { $0.info.startedAt > $1.info.startedAt }
    }

    package func load(_ folder: URL) -> Meeting? { Self.load(folder: folder) }

    package static let unreadableMessage = "Earl couldn't read this meeting (made by a newer version?)."

    /// D-4: reads one meeting folder. Used by the app and by the compatibility tests.
    /// A folder with a meeting.json that doesn't decode comes back as a damaged
    /// meeting (status .failed) so it stays visible; only a folder without one is nil.
    package static func load(folder: URL) -> Meeting? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("meeting.json")) else { return nil }
        let info: MeetingInfo
        do {
            info = try decoder.decode(MeetingInfo.self, from: data)
        } catch {
            NSLog("Earl: meeting.json in %@ didn't decode: %@", folder.lastPathComponent, String(describing: error))
            let started = (try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let damaged = MeetingInfo(title: folder.lastPathComponent, titleIsDefault: true, startedAt: started,
                                      duration: 0, status: .failed, error: unreadableMessage)
            return Meeting(id: folder.lastPathComponent, folder: folder, info: damaged, turns: [], summary: "",
                           files: files(in: folder), speakers: [], isUnreadable: true)
        }
        let turns = (try? Data(contentsOf: folder.appendingPathComponent("transcript.json")))
            .flatMap { try? decoder.decode([Turn].self, from: $0) } ?? []
        let summary = (try? String(contentsOf: folder.appendingPathComponent("summary.md"), encoding: .utf8)) ?? ""
        return Meeting(id: folder.lastPathComponent, folder: folder, info: info, turns: turns,
                       summary: summary, files: files(in: folder), speakers: readSpeakers(in: folder))
    }

    private static func files(in folder: URL) -> [MeetingFile] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return urls.map { url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return MeetingFile(name: url.lastPathComponent, bytes: Int64(size))
        }
        .sorted { $0.bytes > $1.bytes }
    }

    package func create(startedAt: Date, microphone: String?) throws -> Meeting {
        let folder = root.appendingPathComponent(Self.folderFormatter.string(from: startedAt), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var info = MeetingInfo(
            title: "Meeting \(startedAt.formatted(date: .abbreviated, time: .shortened))",
            titleIsDefault: true, startedAt: startedAt, duration: 0, status: .recording, error: nil)
        info.microphone = microphone
        try save(info, in: folder)
        return Meeting(id: folder.lastPathComponent, folder: folder, info: info, turns: [], summary: "", files: [])
    }

    package struct UnreadableFolder: Error {}

    /// D-4: false when the folder holds a meeting.json that doesn't decode: a newer
    /// Earl wrote it, and nothing here may overwrite it. True when it's missing or valid.
    package static func canWrite(folder: URL) -> Bool {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("meeting.json")) else { return true }
        return (try? decoder.decode(MeetingInfo.self, from: data)) != nil
    }

    private func guardWrite(_ folder: URL) throws {
        guard Self.canWrite(folder: folder) else { throw UnreadableFolder() }
    }

    package func save(_ info: MeetingInfo, in folder: URL) throws {
        try guardWrite(folder)
        try Self.encoder.encode(info).write(to: folder.appendingPathComponent("meeting.json"), options: .atomic)
    }

    package func saveTranscript(_ turns: [Turn], in folder: URL) throws {
        try guardWrite(folder)
        try Self.encoder.encode(turns).write(to: folder.appendingPathComponent("transcript.json"), options: .atomic)
    }

    package func saveSummary(_ summary: String, in folder: URL) throws {
        try guardWrite(folder)
        try summary.write(to: folder.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
    }

    /// Writes transcript.md, a readable copy of the whole meeting for use outside the app.
    package func saveMarkdown(_ meeting: Meeting) {
        guard !meeting.isUnreadable, Self.canWrite(folder: meeting.folder) else { return }
        try? meeting.markdown.write(
            to: meeting.folder.appendingPathComponent("transcript.md"), atomically: true, encoding: .utf8)
    }

    package func deleteAudio(in folder: URL) {
        guard Self.canWrite(folder: folder) else { return }
        for name in Self.audioFiles {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    package init(root: URL) {
        self.root = root
    }
}

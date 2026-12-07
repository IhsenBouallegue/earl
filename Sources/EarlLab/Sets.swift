import EarlCore
import EarlTestKit
import Foundation

/// One meeting the bench runs on: a synthetic one with its answer key, or a
/// copy of a real one (numbers only, never its words).
struct LabMeeting {
    var name: String
    var folder: URL
    var truth: SyntheticTruth? = nil
    var info: MeetingInfo? = nil
    /// A golden meeting's folder name, to find its reference transcripts; never printed.
    var source: String? = nil

    var system: URL { folder.appendingPathComponent("system-16k.wav") }
    var mic: URL { folder.appendingPathComponent("mic-16k.wav") }
}

enum Sets {
    /// Bench files live here, outside the repo and outside ~/Meetings.
    static var scratch: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp", isDirectory: true)
            .appendingPathComponent("earl-lab", isDirectory: true)
    }

    static func meetings(_ o: LabOptions) throws -> [LabMeeting] {
        switch o.set {
        case "golden": try golden(o.meetings)
        case "all": try synthetic(presets: o.presets.isEmpty ? o.step.defaultPresets : o.presets,
                                  seeds: o.seeds.isEmpty ? o.step.defaultSeeds : o.seeds,
                                  minutes: o.minutes ?? o.step.defaultMinutes) + golden(o.meetings)
        default: try synthetic(presets: o.presets.isEmpty ? o.step.defaultPresets : o.presets,
                               seeds: o.seeds.isEmpty ? o.step.defaultSeeds : o.seeds, minutes: o.minutes ?? o.step.defaultMinutes)
        }
    }

    /// T-1's synthetic meetings, made once per preset, seed and length and kept.
    static func synthetic(presets: [String], seeds: [UInt64], minutes: Double) throws -> [LabMeeting] {
        try presets.flatMap { name -> [LabMeeting] in
            guard let preset = SyntheticMeeting.Preset(rawValue: name) else {
                throw LabError.usage("No preset \(name); presets: \(SyntheticMeeting.Preset.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            return try seeds.map { seed in
                let folder = scratch.appendingPathComponent("synthetic/\(name)-seed\(seed)-\(minutes)min", isDirectory: true)
                let truthURL = folder.appendingPathComponent("truth.json")
                let meeting: SyntheticMeeting
                if let truth = try? SyntheticTruth.load(truthURL),
                   FileManager.default.fileExists(atPath: folder.appendingPathComponent("mic-16k.wav").path) {
                    meeting = SyntheticMeeting(folder: folder, truth: truth)
                } else {
                    let started = Date()
                    meeting = try SyntheticMeeting.make(preset: preset, seed: seed, minutes: minutes, in: folder)
                    print(String(format: "[lab] made %@-%d in %.0f s", name, seed, Date().timeIntervalSince(started)))
                }
                return LabMeeting(name: "\(name)-\(seed)", folder: folder, truth: meeting.truth, info: nil)
            }
        }
    }

    /// Copies of real meetings (`--meetings`, else EARL_GOLDEN_MEETINGS): audio
    /// and meeting.json only, under $TMPDIR. Named by number in the table.
    static func golden(_ names: [String]) throws -> [LabMeeting] {
        let names = names.isEmpty
            ? (ProcessInfo.processInfo.environment["EARL_GOLDEN_MEETINGS"] ?? "").split(separator: ":").map(String.init) : names
        guard !names.isEmpty else { throw LabError.usage("--set golden needs --meetings or EARL_GOLDEN_MEETINGS.") }
        let fm = FileManager.default
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try names.enumerated().map { i, name in
            let source = fm.homeDirectoryForCurrentUser.appendingPathComponent("Meetings/\(name)", isDirectory: true)
            let copy = scratch.appendingPathComponent("golden/\(name)", isDirectory: true)
            try SafeCopy.check(copy)
            try fm.createDirectory(at: copy, withIntermediateDirectories: true)
            for file in ["meeting.json", "mic-16k.wav", "system-16k.wav"] where !fm.fileExists(atPath: copy.appendingPathComponent(file).path) {
                guard fm.fileExists(atPath: source.appendingPathComponent(file).path) else {
                    throw LabError.missing("\(name) has no \(file).")
                }
                try fm.copyItem(at: source.appendingPathComponent(file), to: copy.appendingPathComponent(file))
            }
            let info = try decoder.decode(MeetingInfo.self, from: Data(contentsOf: copy.appendingPathComponent("meeting.json")))
            return LabMeeting(name: "meeting \(i + 1)", folder: copy, truth: nil, info: info, source: name)
        }
    }

    /// A fresh folder with the meeting's audio, so a run's files never mix with another's.
    static func workCopy(of meeting: LabMeeting, tracks: [String] = ["mic-16k.wav", "system-16k.wav"]) throws -> URL {
        let work = scratch.appendingPathComponent("work/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        for name in tracks {
            try FileManager.default.copyItem(at: meeting.folder.appendingPathComponent(name), to: work.appendingPathComponent(name))
        }
        return work
    }
}

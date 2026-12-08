import Foundation

/// E-1: what `tools/lab.sh` was asked to run.
///
///     lab.sh <step> <engine>[:<variant>][,…] [--set synthetic|golden] [--param key=value …]
///            [--presets a,b] [--seeds 1,2] [--minutes M] [--models DIR] [--whisper-cli PATH]
///            [--meetings <folder>[:<folder>…]]
struct LabOptions: Equatable {
    enum Step: String, CaseIterable { case asr, speakers, echo, notes, names, voices, liveSpeakers = "live-speakers", live }

    var step: Step
    var engines: [EngineChoice]
    var set = "synthetic"
    var params: [String: String] = [:]
    /// Empty: the step's own presets.
    var presets: [String] = []
    /// Empty: the step's own seeds.
    var seeds: [UInt64] = []
    /// nil: the step's own length.
    var minutes: Double?
    /// Earl's models folder (read only): Whisper files, speakers/, parakeet/.
    var models = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Earl/models")
    var whisperCLI = "/opt/homebrew/bin/whisper-cli"
    /// For `--set golden`: meeting folder names under ~/Meetings, copied into $TMPDIR first.
    var meetings: [String] = []

    static let usage = """
    usage: lab.sh <step> <engine>[:<variant>][,…] [--set synthetic|golden|series] [--param key=value …]
                  [--presets a,b] [--seeds 1,2] [--minutes M] [--models DIR] [--whisper-cli PATH] [--meetings a:b]
      steps and engines: asr whisper[:<model file>] parakeet ultra · speakers pyannote · echo echo
                         notes lmstudio:<model> ollama:<model> custom:<model> (--set series: earlier notes in the prompt)
                         names lmstudio:<model> ollama:<model> · voices pyannote · live-speakers sortformer nemotron3[:<preset>]
                         live nemotron[:<language>] (--set all: synthetic and golden; --param reset=3 reference=<golden dir>)
    """

    static func parse(_ args: [String]) throws -> LabOptions {
        guard args.count >= 2 else { throw LabError.usage("Name a step and its engines.") }
        guard let step = Step(rawValue: args[0]) else {
            throw LabError.usage("No step \"\(args[0])\"; steps: \(Step.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        let engines = args[1].split(separator: ",").map { part -> EngineChoice in
            let bits = part.split(separator: ":", maxSplits: 1).map(String.init)
            return EngineChoice(name: bits[0], variant: bits.count > 1 ? bits[1] : nil)
        }
        for e in engines where !step.engines.contains(e.name) {
            throw LabError.usage("\(step.rawValue) runs \(step.engines.joined(separator: ", ")), not \(e.name).")
        }
        var o = LabOptions(step: step, engines: engines)
        var i = 2
        func value() throws -> String {
            guard i + 1 < args.count else { throw LabError.usage("\(args[i]) needs a value.") }
            i += 1
            return args[i]
        }
        while i < args.count {
            switch args[i] {
            case "--set": o.set = try value()
            case "--param":
                let pair = try value().split(separator: "=", maxSplits: 1).map(String.init)
                guard pair.count == 2, !pair[0].isEmpty else { throw LabError.usage("--param takes key=value.") }
                o.params[pair[0]] = pair[1]
            case "--presets": o.presets = try value().split(separator: ",").map(String.init)
            case "--seeds":
                o.seeds = try value().split(separator: ",").map {
                    guard let n = UInt64($0) else { throw LabError.usage("Seeds are numbers: \($0).") }
                    return n
                }
            case "--minutes":
                guard let m = Double(try value()), m > 0 else { throw LabError.usage("--minutes takes a number.") }
                o.minutes = m
            case "--models": o.models = URL(fileURLWithPath: (try value() as NSString).expandingTildeInPath, isDirectory: true)
            case "--whisper-cli": o.whisperCLI = try value()
            case "--meetings": o.meetings = try value().split(whereSeparator: { $0 == ":" || $0 == "," }).map(String.init)
            default: throw LabError.usage("Unknown option \(args[i]).")
            }
            i += 1
        }
        guard ["synthetic", "golden", "series", "all"].contains(o.set) else { throw LabError.usage("Sets: synthetic, golden, series, all.") }
        if o.set == "all", step != .live { throw LabError.usage("--set all (synthetic and golden) is for the live step.") }
        if o.set == "series", step != .notes { throw LabError.usage("The series set is for the notes step.") }
        if o.set == "golden", ![.asr, .live].contains(step) { throw LabError.usage("The golden set is for asr; \(step.rawValue) needs answer keys.") }
        let unknown = Set(o.params.keys).subtracting(step.params)
        guard unknown.isEmpty else {
            throw LabError.usage("\(step.rawValue) doesn't know \(unknown.sorted().joined(separator: ", ")); "
                                 + "it takes \(step.params.sorted().joined(separator: ", ")).")
        }
        return o
    }
}

extension LabOptions.Step {
    var engines: [String] {
        switch self {
        case .asr: ["whisper", "parakeet", "ultra"]
        case .speakers, .voices: ["pyannote"]
        case .echo: ["echo"]
        case .notes: ["lmstudio", "ollama", "custom"]
        case .names: ["lmstudio", "ollama"]
        case .liveSpeakers: ["sortformer", "nemotron3"]
        case .live: ["nemotron"]
        }
    }

    /// The engine the app runs today: its row comes first.
    var defaultEngine: String { engines[0] }

    var defaultPresets: [String] {
        switch self {
        case .asr: ["clean", "realistic", "german", "mixed"]
        case .speakers: ["clean"]
        case .echo: ["speakers", "realistic"]
        case .notes: ["realistic", "german", "requests", "requests-de"]
        case .names, .voices: ["realistic"]
        case .liveSpeakers: ["clean", "realistic", "hard"]
        case .live: ["clean", "realistic", "german", "mixed"]
        }
    }

    var defaultSeeds: [UInt64] {
        switch self {
        case .names, .voices: [1, 2, 3]
        case .liveSpeakers: [1, 2]
        default: [1]
        }
    }

    /// Minutes of synthetic meeting (the notes step: of script).
    var defaultMinutes: Double {
        switch self {
        case .notes: 6
        case .voices: 4
        default: 5
        }
    }

    var params: Set<String> {
        switch self {
        case .asr: Set(["mic-gate"]).union(PyannoteParams.keys)
        case .speakers: PyannoteParams.keys.union(["whisper-model"])
        case .echo: []
        case .notes: ["prompt", "reasoning", "url", "context", "series-context"]
        case .names: ["reasoning", "url"]
        case .voices: ["strict", "attendee"]
        case .liveSpeakers: ["palettized"]
        case .live: ["reset", "reference"]
        }
    }
}

/// One engine on the command line: `whisper:ggml-small.bin`.
struct EngineChoice: Equatable {
    var name: String
    var variant: String?

    var label: String { variant.map { "\(name):\($0)" } ?? name }
}

enum LabError: Error, CustomStringConvertible {
    case usage(String)
    case missing(String)

    var description: String {
        switch self {
        case .usage(let s), .missing(let s): s
        }
    }
}

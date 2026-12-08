import SwiftUI

// What Earl will do, shown rather than told: a small, made-up piece of
// Earl's own UI beside each Settings panel's controls. Every preview follows
// the settings live. The names and lines in them are invented.

/// The call offer, as it will appear (or what happens instead).
struct CallOfferPreview: View {
    let action: CallDetectionMachine.StartAction
    let shortcut: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                EarlAvatar(size: 30)
                switch action {
                case .ask: Text("Shall I record?").font(.earlVoice(size: 19))
                case .record: Text("Recording.").font(.earlVoice(size: 19))
                case .nothing: Text("Quiet.").font(.earlVoice(size: 19))
                }
            }
            Text(action == .nothing ? "Nothing pops up. Press Record\(shortcut.map { " or \($0)" } ?? "")."
                                    : "Teams started a call.")
                .font(.system(size: 14))
                .foregroundStyle(Paper.inkMuted)
            if action == .ask {
                HStack(spacing: 8) {
                    Text("Record").font(.system(size: 13, weight: .semibold)).foregroundStyle(Paper.paper)
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Paper.ink, in: Capsule())
                    Text("Not now").font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Paper.paperSoft, in: Capsule())
                }
            } else if action == .record {
                HStack(spacing: 6) {
                    Circle().fill(Paper.live).frame(width: 8, height: 8)
                    Text("Started by itself").font(.system(size: 13, weight: .medium))
                }
            }
        }
        .foregroundStyle(Paper.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Paper.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}

/// A meeting named after its calendar event, with who was invited.
struct CalendarPreview: View {
    let on: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(on ? "Weekly planning" : "Untitled call")
                .font(.paperTitle(size: 20))
                .foregroundStyle(Paper.ink)
                .contentTransition(.opacity)
            if on {
                HStack(spacing: -6) {
                    PreviewFace(initial: "A", voice: VoicePalette.voice(0))
                    PreviewFace(initial: "B", voice: VoicePalette.voice(1))
                    PreviewFace(initial: "P", voice: VoicePalette.voice(2))
                }
                Text("Anna, Ben and Priya were invited.")
                    .font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
            } else {
                Text("No title, no invite list.").font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The brief Earl sends before a repeat meeting.
struct BriefPreview: View {
    let on: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(EarlVoice.beforeYouGoIn).font(.earlVoice(size: 18))
            Text(on ? "Two of your to-dos from last time are still open." : "No brief. You go in as you are.")
                .font(.system(size: 14))
                .fixedSize(horizontal: false, vertical: true)
            if on {
                Text("In 10 min · Weekly planning")
                    .font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
            }
        }
        .foregroundStyle(Paper.ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Paper.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(on ? 1 : 0.6)
    }
}

/// The shortcut as keycaps.
struct KeycapsPreview: View {
    let keys: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(String(key))
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(Paper.ink)
                    .frame(minWidth: 40, minHeight: 40)
                    .background(Paper.card, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Paper.hairline))
                    .shadow(color: .black.opacity(0.10), radius: 0, x: 0, y: 2)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Two tracks: you and the call.
struct TracksPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            track("You", color: Paper.you, seed: 3)
            track("The call", color: Paper.ink, seed: 7)
        }
    }

    private func track(_ name: String, color: Color, seed: Int) -> some View {
        HStack(spacing: 10) {
            Text(name).font(.system(size: 13, weight: .semibold)).frame(width: 58, alignment: .leading)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<28, id: \.self) { i in
                    let h = 4 + CGFloat(((i * 37 + seed * 11) % 17)) * 1.3
                    Capsule().fill(color).frame(width: 2.5, height: h)
                }
            }
            .frame(height: 28)
        }
    }
}

/// Faces on the recording screen, the one talking a little bigger.
struct FacesPreview: View {
    let on: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if on {
                PreviewFace(initial: "A", voice: VoicePalette.voice(0), size: 44, talking: true)
                PreviewFace(initial: "B", voice: VoicePalette.voice(1), size: 36)
            } else {
                PreviewFace(initial: "", voice: VoicePalette.voice(3), size: 40)
                    .overlay(Image(systemName: "person.2.fill").font(.system(size: 15)).foregroundStyle(Paper.ink))
            }
            PreviewFace(initial: "You", voice: VoicePalette.you, size: 36)
        }
        .padding(.vertical, 12)
    }
}

/// A live caption under the talking face.
struct CaptionPreview: View {
    let on: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            PreviewFace(initial: "A", voice: VoicePalette.voice(0), size: 30)
            Text(on ? "…so we ship on Friday." : "Words come after the call.")
                .font(.system(size: 14))
                .foregroundStyle(on ? VoicePalette.voice(0).text : Paper.inkMuted)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(on ? VoicePalette.voice(0).bubble : Paper.card,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(.vertical, 10)
    }
}

/// Two lines of a transcript, each with its speaker.
struct TranscriptPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            line("Anna", VoicePalette.voice(0).text, "Can we ship on Friday?")
            line("You", Paper.youText, "Yes, if the tests pass.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ who: String, _ color: Color, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(who).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
            Text(text).font(.system(size: 14)).foregroundStyle(Paper.ink)
        }
    }
}

/// Names on the voices, guessed or not.
struct NamesPreview: View {
    let on: Bool
    let guessing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if on {
                row(VoicePalette.voice(0), guessing ? "Anna" : "Speaker 1", guessed: guessing)
                row(VoicePalette.voice(1), guessing ? "Ben" : "Speaker 2", guessed: guessing)
            } else {
                row(VoicePalette.voice(3), "Them", guessed: false)
            }
            row(VoicePalette.you, "You", guessed: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ voice: VoiceColors, _ name: String, guessed: Bool) -> some View {
        HStack(spacing: 8) {
            PreviewFace(initial: String(name.prefix(1)), voice: voice, size: 26)
            Text(name).font(.system(size: 14, weight: .medium)).foregroundStyle(Paper.ink)
            if guessed {
                Text("guessed").font(.system(size: 13)).foregroundStyle(Paper.inkMuted)
            }
        }
    }
}

/// The top of the notes: what was decided, and your to-do.
struct NotesPreview: View {
    let on: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if on {
                Text("Decided").font(.paperTitle(size: 15))
                Text("Ship on Friday")
                    .font(.system(size: 14))
                    .padding(.horizontal, 2)
                    .background(alignment: .bottom) { Paper.marker.frame(height: 7).offset(y: -2) }
                Text("Your to-dos").font(.paperTitle(size: 15)).padding(.top, 4)
                Label("Send the release notes", systemImage: "circle").font(.system(size: 14))
            } else {
                Text("No notes. You get the transcript.")
                    .font(.system(size: 14)).foregroundStyle(Paper.inkMuted)
            }
        }
        .foregroundStyle(Paper.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What stays on this Mac after transcribing.
struct KeptPreview: View {
    let textOnly: Bool
    let keepAudio: Bool
    let voices: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            row("Transcript and notes", kept: true)
            row("Audio", kept: !textOnly && keepAudio)
            row("Voice fingerprints", kept: voices)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ what: String, kept: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: kept ? "checkmark.circle.fill" : "xmark.circle")
                .font(.system(size: 17))
                .foregroundStyle(kept ? Paper.ok : Paper.inkMuted)
                .contentTransition(.symbolEffect(.replace))
            Text(what).font(.system(size: 14))
                .foregroundStyle(kept ? Paper.ink : Paper.inkMuted)
                .strikethrough(!kept, color: Paper.inkMuted)
        }
    }
}

/// A round pastel face with an initial, as on the recording screen.
struct PreviewFace: View {
    let initial: String
    let voice: VoiceColors
    var size: CGFloat = 32
    var talking = false

    var body: some View {
        Text(initial)
            .font(.system(size: size * (initial.count > 1 ? 0.3 : 0.42), weight: .semibold))
            .foregroundStyle(Paper.ink)
            .frame(width: size, height: size)
            .background(voice.face, in: Circle())
            .overlay(Circle().strokeBorder(Paper.card, lineWidth: 2))
            .shadow(color: talking ? voice.face.opacity(0.8) : .clear, radius: talking ? 8 : 0)
    }
}

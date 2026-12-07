import EarlCore
import EarlAudio
import EarlStages
import EarlWhisper
import EarlFluid
import EarlLLM
import Foundation

/// K-1: asking the notes model for a meeting's kind. The prompt and the
/// parsing live with `KindGuess` in EarlCore; the model call stays in the app.
extension KindGuess {
    static func ask(_ meeting: Meeting, userName: String?, model: String) async -> MeetingKind? {
        var summarizer = Summarizer()
        summarizer.model = model
        let prompt = prompt(transcript: meeting.transcriptText, title: meeting.info.calendarTitle ?? meeting.info.title,
                            userName: userName, facts: facts(meeting))
        let answer = try? await summarizer.answer(system: system, prompt: prompt, maxTokens: 400, reasoning: false)
        return answer.flatMap(parse)
    }
}

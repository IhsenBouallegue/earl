import Testing
@testable import EarlStages

/// R2-5: faces from the streaming diarizer's voice slots.
struct LiveFacesTests {
    /// Frames of slot probabilities: `slot` talks, the others don't.
    private func frame(_ slot: Int?) -> [Float] { (0..<4).map { $0 == slot ? 0.9 : 0.05 } }

    private func talk(_ faces: inout LiveFaces, slot: Int?, from start: Double, seconds: Double) {
        for k in 0..<Int((seconds / 0.08).rounded()) { faces.add(frame(slot), at: start + Double(k) * 0.08, duration: 0.08) }
    }

    @Test func aVoiceGetsAFaceAfterTalkingASecondAndAHalf() {
        var faces = LiveFaces()
        talk(&faces, slot: 2, from: 0, seconds: 1.2)
        #expect(faces.faces.isEmpty)
        talk(&faces, slot: 2, from: 1.2, seconds: 0.4)
        #expect(faces.faces.map(\.index) == [0])
        #expect(faces.faces[0].slot == 2)
        talk(&faces, slot: 0, from: 2, seconds: 3)
        #expect(faces.faces.map(\.index) == [0, 1]) // numbered by arrival, not by slot
        #expect(abs(faces.faces[1].talk - 3.04) < 0.05)
        #expect(faces.faces[1].segments.count == 1)
        #expect(faces.faces[1].segments[0].start == 2)
        faces.setLatest(frame(0))
        #expect(faces.activeFace == 1)
        faces.setLatest(frame(nil)) // silence: the last voice keeps the floor
        #expect(faces.activeFace == 1)
        faces.setLatest(frame(2))
        #expect(faces.activeFace == 0)
    }

    @Test func facesThatBarelyTalkedArePruned() {
        var faces = LiveFaces()
        talk(&faces, slot: 0, from: 0, seconds: 10)
        talk(&faces, slot: 1, from: 10, seconds: 2) // a laugh, a cough
        faces.prune(at: 20)
        #expect(faces.faces.count == 2) // too early to tell
        faces.prune(at: 45)
        #expect(faces.faces.map(\.index) == [0])
        // The slot can come back as a real voice, with a new number.
        talk(&faces, slot: 1, from: 50, seconds: 4)
        #expect(faces.faces.map(\.index) == [0, 2])
    }

    @Test func segmentsJoinAcrossShortGaps() {
        var faces = LiveFaces()
        talk(&faces, slot: 0, from: 0, seconds: 2)
        talk(&faces, slot: nil, from: 2, seconds: 0.16)
        talk(&faces, slot: 0, from: 2.16, seconds: 1)
        talk(&faces, slot: nil, from: 3.16, seconds: 2)
        talk(&faces, slot: 0, from: 5.16, seconds: 1)
        #expect(faces.faces[0].segments.count == 2)
        #expect(abs(faces.faces[0].segments[0].end - 3.16) < 0.05)
    }
}

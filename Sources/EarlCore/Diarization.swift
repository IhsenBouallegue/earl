import Foundation

/// Who spoke when on one track: segments by voice index, and each voice's
/// print and talk time. What a speaker separator gives the pipeline.
package struct Diarization {
    package var segments: [(start: Double, end: Double, speaker: Int)]
    package var speakers: [(index: Int, embedding: [Float], seconds: Double)]

    package init(segments: [(start: Double, end: Double, speaker: Int)], speakers: [(index: Int, embedding: [Float], seconds: Double)]) {
        self.segments = segments
        self.speakers = speakers
    }
}

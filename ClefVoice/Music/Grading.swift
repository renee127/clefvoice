import Foundation

/// Tunable constants for pitch grading. Change them here.
enum GradingConfig {
    /// A note counts as in tune when |cents off| <= this.
    /// (The README's pitch pipeline mentions 30; the Sprint 1 spec asks for 50 to be forgiving in the simulator.)
    static let toleranceCents: Double = 50
    /// How long the singer must stay inside the tolerance window.
    static let holdDuration: TimeInterval = 0.4
    /// Seconds allowed per sung note before it's marked missed.
    static let noteTimeLimit: TimeInterval = 15
    /// Accept the right note in any octave (people sing an octave away from the reference tone).
    static let octaveForgiving = true
    /// Microphone loudness (RMS, 0...1) below which we assume silence / room noise.
    static let noiseGateRMS: Float = 0.01
    /// Pause after a note is graded so the green/red color is visible.
    static let advanceDelay: TimeInterval = 0.7
}

enum NoteGrade {
    case given      // shown on the staff but not sung (e.g. the first note of an interval)
    case pending
    case active
    case hit
    case miss
}

struct SessionSummary: Equatable {
    let mode: PracticeMode
    let clef: Clef
    let totalQuestions: Int
    let correctCount: Int
    let missedItems: [String]
    /// For interval drills: one entry per prompt: (semitones, wasCorrect)
    let intervalResults: [IntervalResult]

    var accuracy: Double {
        totalQuestions == 0 ? 0 : Double(correctCount) / Double(totalQuestions)
    }
}

struct IntervalResult: Equatable {
    let semitones: Int
    let correct: Bool
}

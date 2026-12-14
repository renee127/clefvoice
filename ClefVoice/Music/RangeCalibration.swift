import Foundation

// Vocal range calibration ("Find my range"): the pure logic, kept free of UI and audio so it is easy to read.
//  - NoteHoldTracker: decides when the singer has held one note steadily long enough to lock it in.
//  - RangeCalibration: sanity checks and the voice-type suggestion.
//  - UserProfile helpers: custom-range label and the "save calibrated range" edit.

// MARK: - Holding a note

/// Watches the stream of pitch readings and reports a note once it has been held steady.
///
/// "Steady" = every voiced reading stays within `toleranceCents` of the same MIDI note for `holdDuration`.
/// Short gaps (a breath, a consonant) and short glitches (one reading an octave off) are forgiven.
struct NoteHoldTracker {
    let holdDuration: TimeInterval
    let toleranceCents: Double
    /// Readings quieter than this are treated as silence / room noise.
    let minimumRMS: Float
    /// How long silence is forgiven before the hold timer restarts.
    let dropoutGrace: TimeInterval
    /// How long off-note readings are forgiven before we decide the singer moved to a new note.
    let glitchGrace: TimeInterval

    /// 0...1 toward the lock-in.
    private(set) var progress: Double = 0
    private var anchorMidi: Int?
    private var holdStart: Date?
    private var lastOnAnchor: Date?

    init(holdDuration: TimeInterval = 1.0,
         toleranceCents: Double = 50,
         minimumRMS: Float = 0.015,
         dropoutGrace: TimeInterval = 0.3,
         glitchGrace: TimeInterval = 0.25) {
        self.holdDuration = holdDuration
        self.toleranceCents = toleranceCents
        self.minimumRMS = minimumRMS
        self.dropoutGrace = dropoutGrace
        self.glitchGrace = glitchGrace
    }

    mutating func reset() {
        anchorMidi = nil
        holdStart = nil
        lastOnAnchor = nil
        progress = 0
    }

    /// Feed one reading (nil = nothing voiced). Returns the locked MIDI note once it has been held long enough.
    mutating func process(_ reading: PitchReading?, at now: Date) -> Int? {
        guard let reading, reading.rms >= minimumRMS else {
            // Silence: forgive a short gap, otherwise start over.
            if let last = lastOnAnchor, now.timeIntervalSince(last) > dropoutGrace { reset() }
            return nil
        }

        if let anchor = anchorMidi, let last = lastOnAnchor {
            let offCents = abs(reading.midi - Double(anchor)) * 100
            if offCents <= toleranceCents {
                lastOnAnchor = now
            } else {
                // Off the held note. A brief glitch is ignored; a lasting move starts a new hold.
                if now.timeIntervalSince(last) > glitchGrace { startHold(on: reading, at: now) }
                return nil
            }
        } else {
            startHold(on: reading, at: now)
        }

        guard let begin = holdStart, let anchor = anchorMidi else { return nil }
        let held = now.timeIntervalSince(begin)
        progress = min(1, held / holdDuration)
        return held >= holdDuration ? anchor : nil
    }

    private mutating func startHold(on reading: PitchReading, at now: Date) {
        anchorMidi = Int(reading.midi.rounded())
        holdStart = now
        lastOnAnchor = now
        progress = 0
    }
}

// MARK: - Result

/// The measured range plus what the app makes of it.
struct CalibratedRange: Equatable {
    let low: Int
    let high: Int
    let suggestedVoice: VoiceType
    /// Why this range can't be saved (nil = fine).
    let problem: String?

    var semitones: Int { high - low }
    var isUsable: Bool { problem == nil }
    var label: String { RangeCalibration.label(low: low, high: high) }
}

enum RangeCalibration {
    /// A range narrower than this (in semitones) asks the singer to redo.
    static let minimumSemitones = 5

    /// "F3 – D5"
    static func label(low: Int, high: Int) -> String {
        "\(MusicTheory.noteName(midi: low)) – \(MusicTheory.noteName(midi: high))"
    }

    static func evaluate(low: Int, high: Int) -> CalibratedRange {
        var problem: String?
        if high <= low {
            problem = "Your highest note needs to be above your lowest note. Let's try again."
        } else if high - low < minimumSemitones {
            problem = "That range is only \(high - low) semitones. Try again and really slide to the edges of your voice (comfortably)."
        }
        return CalibratedRange(low: low,
                               high: high,
                               suggestedVoice: suggestedVoice(low: low, high: high),
                               problem: problem)
    }

    /// The preset (Soprano, Alto, Tenor, Bass) whose range overlaps the measured range the most.
    /// Score = shared notes / total notes covered by either range; ties go to the closer centre.
    static func suggestedVoice(low: Int, high: Int) -> VoiceType {
        let lo = min(low, high)
        let hi = max(low, high)
        var best = VoiceType.alto
        var bestScore = -1.0
        var bestDistance = Double.greatestFiniteMagnitude
        for voice in VoiceType.allCases {
            let preset = voice.range
            let overlap = max(0, min(hi, preset.upperBound) - max(lo, preset.lowerBound) + 1)
            let union = (hi - lo + 1) + (preset.upperBound - preset.lowerBound + 1) - overlap
            let score = union > 0 ? Double(overlap) / Double(union) : 0
            let distance = abs(Double(lo + hi) / 2 - Double(preset.lowerBound + preset.upperBound) / 2)
            if score > bestScore + 1e-9 || (abs(score - bestScore) <= 1e-9 && distance < bestDistance) {
                best = voice
                bestScore = score
                bestDistance = distance
            }
        }
        return best
    }
}

// MARK: - UserProfile helpers

extension UserProfile {
    /// The range drills use, as text, e.g. "F3 – D5".
    var rangeLabel: String {
        let range = midiRange
        return RangeCalibration.label(low: range.lowerBound, high: range.upperBound)
    }

    /// True when the notes differ from the selected voice type's preset (i.e. the user calibrated).
    var isCustomRange: Bool {
        midiRange != voice.range
    }

    /// Stores a calibrated range. `voiceType` is written as raw text on purpose:
    /// the `voice` setter would overwrite min/max with the preset's notes.
    /// RootTabView notices the profile change and SyncService uploads it to Firestore.
    func applyCalibratedRange(low: Int, high: Int, voice suggested: VoiceType) {
        voiceType = suggested.rawValue
        minMidiNote = min(low, high)
        maxMidiNote = max(low, high)
        updatedAt = Date()
    }
}

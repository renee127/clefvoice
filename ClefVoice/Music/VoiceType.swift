import Foundation

/// SATB vocal-range presets (sounding pitch, MIDI numbers).
enum VoiceType: String, CaseIterable, Identifiable {
    case soprano = "Soprano"
    case alto = "Alto"
    case tenor = "Tenor"
    case bass = "Bass"

    var id: String { rawValue }

    /// Comfortable singing range as MIDI numbers.
    /// Soprano C4–A5, Alto F3–D5, Tenor C3–A4, Bass E2–E4.
    var range: ClosedRange<Int> {
        switch self {
        case .soprano: return 60...81
        case .alto: return 53...74
        case .tenor: return 48...69
        case .bass: return 40...64
        }
    }

    var rangeLabel: String {
        "\(MusicTheory.noteName(midi: range.lowerBound)) – \(MusicTheory.noteName(midi: range.upperBound))"
    }
}

/// "Written vs. sounding" helper. Tenors reading treble clef, or basses reading treble clef, would need
/// piles of ledger lines at sounding pitch. We pick the octave shift that keeps the notes readable.
enum Transposition {
    /// Returns an octave shift in semitones (a multiple of 12) to add to sounding pitches to get the
    /// pitch that is *written* on the staff. 0 when the notes already fit the clef well.
    static func writtenShift(for soundingPitches: [Pitch], clef: Clef) -> Int {
        guard !soundingPitches.isEmpty else { return 0 }
        var bestOctaves = 0
        var bestCost = Int.max
        // Try 0 first so ties keep the un-shifted version.
        for octaves in [0, 1, -1, 2, -2] {
            let cost = soundingPitches.reduce(0) { total, pitch in
                let position = StaffMath.position(of: pitch.shifted(octaves: octaves), clef: clef)
                return total + StaffMath.excess(of: position)
            }
            if cost < bestCost {
                bestCost = cost
                bestOctaves = octaves
            }
        }
        return bestOctaves * 12
    }

    static func describe(shift: Int) -> String? {
        switch shift {
        case 0: return nil
        case 12: return "Written an octave higher than it sounds"
        case -12: return "Written an octave lower than it sounds"
        case 24: return "Written two octaves higher than it sounds"
        case -24: return "Written two octaves lower than it sounds"
        default: return nil
        }
    }
}

import Foundation

/// A spelled musical pitch, e.g. "C♯4" or "B♭3".
///
/// We keep the letter name, accidental, and octave separately (instead of only a MIDI number)
/// because the staff needs to know *which line or space* to draw a note on. F♯4 and G♭4 sound
/// the same (MIDI 66) but sit on different staff positions.
struct Pitch: Hashable, Identifiable {
    /// 0 = C, 1 = D, 2 = E, 3 = F, 4 = G, 5 = A, 6 = B
    let letter: Int
    /// -1 = flat, 0 = natural, +1 = sharp (double accidentals are supported but rare)
    let accidental: Int
    /// Scientific pitch octave. Middle C is C4 (MIDI 60).
    let octave: Int

    var id: Int { diatonicIndex * 10 + accidental + 5 }

    static let letterNames = ["C", "D", "E", "F", "G", "A", "B"]
    /// Semitones from C for each natural letter.
    static let naturalSemitones = [0, 2, 4, 5, 7, 9, 11]

    // MARK: Derived values

    /// MIDI note number (C4 = 60, A4 = 69).
    var midi: Int {
        12 * (octave + 1) + Pitch.naturalSemitones[letter] + accidental
    }

    /// Count of letter-steps from C0. Each staff line/space is one diatonic step.
    var diatonicIndex: Int { octave * 7 + letter }

    var frequency: Double { MusicTheory.frequency(midi: Double(midi)) }

    var accidentalSymbol: String {
        switch accidental {
        case -2: return "𝄫"
        case -1: return "♭"
        case 1: return "♯"
        case 2: return "𝄪"
        default: return ""
        }
    }

    /// e.g. "C♯4"
    var name: String { "\(Pitch.letterNames[letter])\(accidentalSymbol)\(octave)" }

    /// e.g. "C♯"
    var nameWithoutOctave: String { "\(Pitch.letterNames[letter])\(accidentalSymbol)" }

    // MARK: Construction

    /// Natural-letter pitch (no accidental). `letter` may be any integer; it wraps into later octaves.
    static func natural(letter: Int, octave: Int) -> Pitch {
        Pitch(letter: letter, accidental: 0, octave: octave)
    }

    /// Build a pitch for a MIDI number whose pitch class is a white key (C D E F G A B).
    /// Returns nil for black keys.
    static func whiteKey(midi: Int) -> Pitch? {
        let pitchClass = ((midi % 12) + 12) % 12
        guard let letter = naturalSemitones.firstIndex(of: pitchClass) else { return nil }
        return Pitch(letter: letter, accidental: 0, octave: midi / 12 - 1)
    }

    /// Spell any MIDI number using sharps (or flats).
    static func spelled(midi: Int, preferFlats: Bool = false) -> Pitch {
        let sharps: [(Int, Int)] = [(0, 0), (0, 1), (1, 0), (1, 1), (2, 0), (3, 0),
                                    (3, 1), (4, 0), (4, 1), (5, 0), (5, 1), (6, 0)]
        let flats: [(Int, Int)] = [(0, 0), (1, -1), (1, 0), (2, -1), (2, 0), (3, 0),
                                   (4, -1), (4, 0), (5, -1), (5, 0), (6, -1), (6, 0)]
        let pitchClass = ((midi % 12) + 12) % 12
        let entry = (preferFlats ? flats : sharps)[pitchClass]
        return Pitch(letter: entry.0, accidental: entry.1, octave: Int((Double(midi) / 12.0).rounded(.down)) - 1)
    }

    /// Move up (or down) by `steps` letter names and pick the accidental needed to land exactly on
    /// `semitones` above this pitch. This is how a "major 3rd" becomes the *correctly spelled* note.
    func transposed(semitones: Int, letterSteps: Int) -> Pitch {
        let targetMidi = midi + semitones
        let rawLetter = letter + letterSteps
        let newOctave = octave + Int((Double(rawLetter) / 7.0).rounded(.down))
        let newLetter = ((rawLetter % 7) + 7) % 7
        let natural = 12 * (newOctave + 1) + Pitch.naturalSemitones[newLetter]
        return Pitch(letter: newLetter, accidental: targetMidi - natural, octave: newOctave)
    }

    /// Same note name, different octave (used for written-vs-sounding transposition).
    func shifted(octaves: Int) -> Pitch {
        Pitch(letter: letter, accidental: accidental, octave: octave + octaves)
    }
}

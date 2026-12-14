import Foundation

/// Note / MIDI / frequency / cents conversions and solfège labels.
enum MusicTheory {
    static let concertA: Double = 440

    // MARK: Frequency <-> MIDI

    /// Frequency in Hz for a (possibly fractional) MIDI note number. A4 = 69 = 440 Hz.
    static func frequency(midi: Double) -> Double {
        concertA * pow(2.0, (midi - 69.0) / 12.0)
    }

    /// Continuous MIDI number for a frequency: 69 + 12 * log2(f / 440).
    static func midi(frequency: Double) -> Double {
        69.0 + 12.0 * log2(frequency / concertA)
    }

    // MARK: Names

    private static let sharpNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    /// "A4", "C♯3", ... for any MIDI note (sharp spelling).
    static func noteName(midi: Int, includeOctave: Bool = true) -> String {
        let pitchClass = ((midi % 12) + 12) % 12
        let octave = Int((Double(midi) / 12.0).rounded(.down)) - 1
        return includeOctave ? "\(sharpNames[pitchClass])\(octave)" : sharpNames[pitchClass]
    }

    // MARK: Cents

    /// Signed offset in cents from a target MIDI note. Negative = flat, positive = sharp.
    /// - Parameter octaveForgiving: if true, singing the right note in a different octave counts
    ///   (people naturally sing an octave lower/higher than a reference tone).
    static func centsOff(sungMidi: Double, targetMidi: Int, octaveForgiving: Bool = false) -> Double {
        var cents = (sungMidi - Double(targetMidi)) * 100.0
        if octaveForgiving {
            // Fold into the range -600 ... +600 cents.
            cents = cents.truncatingRemainder(dividingBy: 1200)
            if cents > 600 { cents -= 1200 }
            if cents < -600 { cents += 1200 }
        }
        return cents
    }

    // MARK: Solfège (movable do, chromatic)

    private static let solfegeTable = ["Do", "Ra", "Re", "Me", "Mi", "Fa", "Se", "Sol", "Le", "La", "Te", "Ti"]

    /// Movable-do syllable for `midi` when `tonicMidi` is "Do".
    static func solfege(midi: Int, tonicMidi: Int) -> String {
        let offset = (((midi - tonicMidi) % 12) + 12) % 12
        return solfegeTable[offset]
    }
}

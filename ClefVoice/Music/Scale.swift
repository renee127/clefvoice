import Foundation

enum ScaleKind: String, CaseIterable {
    case major = "Major"
    case minor = "Minor"

    /// Semitone offsets from the tonic for degrees 1...8 (natural minor for .minor).
    var semitoneOffsets: [Int] {
        switch self {
        case .major: return [0, 2, 4, 5, 7, 9, 11, 12]
        case .minor: return [0, 2, 3, 5, 7, 8, 10, 12]
        }
    }

    /// Correctly spelled one-octave ascending scale (8 notes) from a natural-letter tonic.
    func notes(from tonic: Pitch) -> [Pitch] {
        semitoneOffsets.enumerated().map { degreeIndex, offset in
            tonic.transposed(semitones: offset, letterSteps: degreeIndex)
        }
    }
}

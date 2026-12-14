import Foundation

enum Clef: String, CaseIterable, Identifiable {
    case treble = "Treble"
    case bass = "Bass"

    var id: String { rawValue }

    /// Unicode musical symbol. (If your font lacks it, the staff also shows a text label.)
    var symbol: String { self == .treble ? "𝄞" : "𝄢" }

    /// Diatonic index (see `Pitch.diatonicIndex`) of the bottom staff line.
    /// Treble: E4 = 4*7 + 2 = 30.  Bass: G2 = 2*7 + 4 = 18.
    var bottomLineDiatonicIndex: Int { self == .treble ? 30 : 18 }

    /// Comfortable pitch window, measured in staff steps above the bottom line.
    /// Two ledger lines below/above the staff is still easy to read.
    static let comfortableSteps: ClosedRange<Int> = -4...12
}

/// Staff geometry: where a pitch sits on the lines and spaces.
enum StaffMath {
    /// Position in half-lines above the bottom line:
    /// 0 = bottom line, 1 = first space, 2 = second line ... 8 = top line, 9 = space above, 10 = first ledger above.
    /// Negative values are below the staff (-2 = first ledger line below).
    static func position(of pitch: Pitch, clef: Clef) -> Int {
        pitch.diatonicIndex - clef.bottomLineDiatonicIndex
    }

    /// Staff positions at which ledger lines must be drawn for a note at `position`.
    static func ledgerLinePositions(for position: Int) -> [Int] {
        if position <= -2 {
            let end = position % 2 == 0 ? position : position + 1
            return Array(stride(from: -2, through: end, by: -2))
        } else if position >= 10 {
            let end = position % 2 == 0 ? position : position - 1
            return Array(stride(from: 10, through: end, by: 2))
        }
        return []
    }

    /// How far outside the comfortable reading window a note is (0 if inside).
    static func excess(of position: Int) -> Int {
        if position < Clef.comfortableSteps.lowerBound { return Clef.comfortableSteps.lowerBound - position }
        if position > Clef.comfortableSteps.upperBound { return position - Clef.comfortableSteps.upperBound }
        return 0
    }
}

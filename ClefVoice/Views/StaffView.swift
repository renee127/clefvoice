import SwiftUI

/// A note to draw. `pitch` is the *written* pitch (already shifted for the clef).
struct StaffNote: Identifiable {
    let id: Int
    let pitch: Pitch
    let solfege: String?
    let grade: NoteGrade
}

/// A native SwiftUI `Canvas` five-line staff: clef, ledger lines, note heads with stems, accidentals,
/// optional solfège labels, and grading colors (green = hit, red = miss, blue = current note).
struct StaffView: View {
    let clef: Clef
    let notes: [StaffNote]
    var showSolfege: Bool = true

    private let lineSpacing: CGFloat = 14

    var body: some View {
        Canvas { context, size in
            let midY = size.height / 2 - 6              // y of the middle line (staff position 4)
            let step = lineSpacing / 2                  // one staff position = half a line spacing
            func y(for position: Int) -> CGFloat { midY - CGFloat(position - 4) * step }

            let staffLeft: CGFloat = 8
            let staffRight = size.width - 8
            let lineColor = GraphicsContext.Shading.color(.primary.opacity(0.85))

            // 1. Five staff lines (positions 0, 2, 4, 6, 8)
            for position in stride(from: 0, through: 8, by: 2) {
                var line = Path()
                line.move(to: CGPoint(x: staffLeft, y: y(for: position)))
                line.addLine(to: CGPoint(x: staffRight, y: y(for: position)))
                context.stroke(line, with: lineColor, lineWidth: 1.2)
            }

            // 2. Clef symbol + text label
            var clefText = context.resolve(Text(clef.symbol).font(.system(size: lineSpacing * 5.2)))
            clefText.shading = .color(.primary)
            let clefCenterY = clef == .treble ? y(for: 3) : y(for: 6)
            context.draw(clefText, at: CGPoint(x: staffLeft + 22, y: clefCenterY), anchor: .center)
            var clefLabel = context.resolve(Text(clef.rawValue).font(.system(size: 9, weight: .semibold)))
            clefLabel.shading = .color(.secondary)
            context.draw(clefLabel, at: CGPoint(x: staffLeft + 22, y: y(for: 0) + lineSpacing * 3.2), anchor: .center)

            // 3. Notes
            let firstNoteX = staffLeft + 70
            let available = max(staffRight - firstNoteX - 10, 40)
            let slot = available / CGFloat(max(notes.count, 1))
            let headWidth = lineSpacing * 1.35
            let headHeight = lineSpacing * 0.98

            for (index, note) in notes.enumerated() {
                let x = notes.count == 1 ? firstNoteX + available / 2 : firstNoteX + slot * (CGFloat(index) + 0.5)
                let position = StaffMath.position(of: note.pitch, clef: clef)
                let noteY = y(for: position)
                let color = Self.color(for: note.grade)

                // Ledger lines
                for ledger in StaffMath.ledgerLinePositions(for: position) {
                    var line = Path()
                    line.move(to: CGPoint(x: x - headWidth * 0.95, y: y(for: ledger)))
                    line.addLine(to: CGPoint(x: x + headWidth * 0.95, y: y(for: ledger)))
                    context.stroke(line, with: lineColor, lineWidth: 1.2)
                }

                // Stem (up for notes below the middle line, down otherwise)
                let stemUp = position < 4
                var stem = Path()
                let stemX = stemUp ? x + headWidth / 2 - 0.8 : x - headWidth / 2 + 0.8
                stem.move(to: CGPoint(x: stemX, y: noteY))
                stem.addLine(to: CGPoint(x: stemX, y: noteY + (stemUp ? -1 : 1) * lineSpacing * 3.3))
                context.stroke(stem, with: .color(color), lineWidth: 1.6)

                // Note head: a slightly tilted filled ellipse
                let head = Path(ellipseIn: CGRect(x: -headWidth / 2, y: -headHeight / 2,
                                                  width: headWidth, height: headHeight))
                    .applying(CGAffineTransform(rotationAngle: -.pi / 9)
                        .concatenating(CGAffineTransform(translationX: x, y: noteY)))
                context.fill(head, with: .color(color))

                // Accidental
                if note.pitch.accidental != 0 {
                    var accidental = context.resolve(Text(note.pitch.accidentalSymbol)
                        .font(.system(size: lineSpacing * 2.2)))
                    accidental.shading = .color(color)
                    context.draw(accidental, at: CGPoint(x: x - headWidth * 1.35, y: noteY), anchor: .center)
                }

                // Solfège label under the staff
                if showSolfege, let solfege = note.solfege {
                    var label = context.resolve(Text(solfege).font(.system(size: 15, weight: .semibold, design: .rounded)))
                    label.shading = .color(note.grade == .pending ? Color.secondary : color)
                    context.draw(label, at: CGPoint(x: x, y: size.height - 14), anchor: .center)
                }
            }
        }
        .frame(height: 230)
        .accessibilityElement()
        .accessibilityLabel("\(clef.rawValue) clef staff")
        .accessibilityValue(notes.map { $0.pitch.name }.joined(separator: ", "))
    }

    static func color(for grade: NoteGrade) -> Color {
        switch grade {
        case .given: return .secondary
        case .pending: return .primary
        case .active: return .blue
        case .hit: return .green
        case .miss: return .red
        }
    }
}

#Preview("Treble: C major with ledger lines") {
    let pitches = ScaleKind.major.notes(from: Pitch.natural(letter: 0, octave: 4))
    let notes = pitches.enumerated().map { index, pitch in
        StaffNote(id: index, pitch: pitch,
                  solfege: MusicTheory.solfege(midi: pitch.midi, tonicMidi: 60),
                  grade: index < 3 ? .hit : (index == 3 ? .active : .pending))
    }
    StaffView(clef: .treble, notes: notes).padding()
}

#Preview("Bass: accidentals") {
    let pitches = ScaleKind.minor.notes(from: Pitch.natural(letter: 2, octave: 3))
    let notes = pitches.enumerated().map { index, pitch in
        StaffNote(id: index, pitch: pitch, solfege: nil, grade: index == 2 ? .miss : .pending)
    }
    StaffView(clef: .bass, notes: notes, showSolfege: false).padding()
}

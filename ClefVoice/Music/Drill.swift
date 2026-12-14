import Foundation

enum PracticeMode: String, CaseIterable, Identifiable {
    case singleNotes = "Single Notes"
    case intervals = "Intervals"
    case scales = "Scales"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .singleNotes: return "music.note"
        case .intervals: return "arrow.up.right"
        case .scales: return "pianokeys"
        }
    }

    var blurb: String {
        switch self {
        case .singleNotes: return "Hear Do, then sing the note on the staff"
        case .intervals: return "Hear the first note, then leap to the second"
        case .scales: return "Sing a major or minor scale, note by note"
        }
    }
}

/// One question in a drill.
struct DrillPrompt: Identifiable {
    let id = UUID()
    let title: String
    /// Reference pitch ("Do") that the Play Reference button sounds. Sounding pitch.
    let tonic: Pitch
    /// Notes drawn on the staff, in sounding pitch.
    let notes: [Pitch]
    /// Indexes into `notes` that the singer must sing, in order. Other notes are "given".
    let targetIndices: [Int]
    /// Semitones for interval prompts (used for IntervalStat). nil otherwise.
    let intervalSemitones: Int?
    /// What to record in `missedItems` if this prompt is missed.
    let missLabel: String
    /// Semitones to add to sounding pitch to get written pitch.
    let writtenShift: Int
}

enum DrillGenerator {
    static let defaultPromptCount = 5

    /// Make a drill for `mode`, keeping all sounding pitches inside `range`.
    static func make(mode: PracticeMode,
                     clef: Clef,
                     range: ClosedRange<Int>,
                     promptCount: Int = defaultPromptCount,
                     focusSemitones: Int? = nil) -> [DrillPrompt] {
        switch mode {
        case .singleNotes: return singleNotes(clef: clef, range: range, count: promptCount)
        case .intervals: return intervals(clef: clef, range: range, count: promptCount, focus: focusSemitones)
        case .scales: return scales(clef: clef, range: range, count: 3)
        }
    }

    // MARK: Helpers

    /// White-key pitches with `lower ... upper` MIDI numbers.
    private static func whiteKeys(in lower: Int, _ upper: Int) -> [Pitch] {
        guard lower <= upper else { return [] }
        return (lower...upper).compactMap { Pitch.whiteKey(midi: $0) }
    }

    private static func prompt(title: String, tonic: Pitch, notes: [Pitch], targets: [Int],
                               semitones: Int?, missLabel: String, clef: Clef) -> DrillPrompt {
        DrillPrompt(title: title, tonic: tonic, notes: notes, targetIndices: targets,
                    intervalSemitones: semitones, missLabel: missLabel,
                    writtenShift: Transposition.writtenShift(for: notes, clef: clef))
    }

    /// Guarantee at least one tonic even for odd custom ranges.
    private static func tonicChoices(range: ClosedRange<Int>, span: Int) -> [Pitch] {
        let choices = whiteKeys(in: range.lowerBound, range.upperBound - span)
        if !choices.isEmpty { return choices }
        return [Pitch.whiteKey(midi: 60) ?? Pitch.natural(letter: 0, octave: 4)]
    }

    // MARK: Single notes

    private static func singleNotes(clef: Clef, range: ClosedRange<Int>, count: Int) -> [DrillPrompt] {
        let tonics = tonicChoices(range: range, span: 12)
        var prompts: [DrillPrompt] = []
        var lastDegree = -1
        for _ in 0..<count {
            let tonic = tonics.randomElement()!
            var degree = Int.random(in: 0...7)
            while degree == lastDegree { degree = Int.random(in: 0...7) }
            lastDegree = degree
            let scale = ScaleKind.major.notes(from: tonic)
            let target = scale[degree]
            prompts.append(prompt(title: "Sing this note",
                                  tonic: tonic,
                                  notes: [target],
                                  targets: [0],
                                  semitones: nil,
                                  missLabel: target.name,
                                  clef: clef))
        }
        return prompts
    }

    // MARK: Intervals

    private static func intervals(clef: Clef, range: ClosedRange<Int>, count: Int, focus: Int?) -> [DrillPrompt] {
        var infos: [IntervalInfo]
        if let focus, let info = IntervalInfo.info(forSemitones: focus) {
            infos = Array(repeating: info, count: count)
        } else {
            infos = Array(IntervalInfo.all.shuffled().prefix(count))
        }
        return infos.map { info in
            let roots = whiteKeys(in: range.lowerBound, range.upperBound - info.semitones)
            let root = roots.randomElement() ?? (Pitch.whiteKey(midi: range.lowerBound) ?? Pitch.natural(letter: 0, octave: 4))
            let target = info.target(above: root)
            return prompt(title: "\(info.name) up",
                          tonic: root,
                          notes: [root, target],
                          targets: [1],
                          semitones: info.semitones,
                          missLabel: info.name,
                          clef: clef)
        }
    }

    // MARK: Scales

    private static func scales(clef: Clef, range: ClosedRange<Int>, count: Int) -> [DrillPrompt] {
        let tonics = tonicChoices(range: range, span: 12)
        let kinds: [ScaleKind] = [.major, .minor, .major, .minor]
        return (0..<count).map { index in
            let tonic = tonics.randomElement()!
            let kind = kinds[index % kinds.count]
            let notes = kind.notes(from: tonic)
            let label = "\(tonic.nameWithoutOctave) \(kind.rawValue) scale"
            return prompt(title: label,
                          tonic: tonic,
                          notes: notes,
                          targets: Array(notes.indices),
                          semitones: nil,
                          missLabel: label,
                          clef: clef)
        }
    }
}

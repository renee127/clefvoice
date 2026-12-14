import Foundation

/// One of the 12 ascending intervals from a minor 2nd (1 semitone) to an octave (12 semitones).
struct IntervalInfo: Identifiable, Hashable {
    let name: String            // "Perfect 5th"
    let shortName: String       // "P5"
    let semitones: Int          // 1...12
    /// Possible letter-name distances (a tritone can be spelled as an augmented 4th or diminished 5th).
    let letterStepOptions: [Int]
    let songTitle: String       // Famous song for the mnemonic
    let songSearchTerm: String  // Term sent to the iTunes Search API
    let songHint: String        // Which notes of the song make the leap

    var id: Int { semitones }

    /// The correctly spelled note this interval lands on above `root`.
    func target(above root: Pitch) -> Pitch {
        var best: Pitch?
        for steps in letterStepOptions {
            let candidate = root.transposed(semitones: semitones, letterSteps: steps)
            if best == nil || abs(candidate.accidental) < abs(best!.accidental) {
                best = candidate
            }
        }
        let result = best ?? Pitch.spelled(midi: root.midi + semitones)
        // Fall back to a plain sharp spelling if we ever end up with a double accidental.
        return abs(result.accidental) > 1 ? Pitch.spelled(midi: root.midi + semitones) : result
    }

    static let all: [IntervalInfo] = [
        IntervalInfo(name: "Minor 2nd", shortName: "m2", semitones: 1, letterStepOptions: [1],
                     songTitle: "Jaws Theme", songSearchTerm: "Jaws Theme John Williams",
                     songHint: "the two-note shark motif"),
        IntervalInfo(name: "Major 2nd", shortName: "M2", semitones: 2, letterStepOptions: [1],
                     songTitle: "Silent Night", songSearchTerm: "Silent Night Christmas",
                     songHint: "\"Si-lent\""),
        IntervalInfo(name: "Minor 3rd", shortName: "m3", semitones: 3, letterStepOptions: [2],
                     songTitle: "Greensleeves", songSearchTerm: "Greensleeves",
                     songHint: "\"A-las\""),
        IntervalInfo(name: "Major 3rd", shortName: "M3", semitones: 4, letterStepOptions: [2],
                     songTitle: "When the Saints Go Marching In", songSearchTerm: "When the Saints Go Marching In",
                     songHint: "\"Oh when the\""),
        IntervalInfo(name: "Perfect 4th", shortName: "P4", semitones: 5, letterStepOptions: [3],
                     songTitle: "Amazing Grace", songSearchTerm: "Amazing Grace",
                     songHint: "\"A-ma-zing\""),
        IntervalInfo(name: "Tritone", shortName: "TT", semitones: 6, letterStepOptions: [3, 4],
                     songTitle: "Maria (West Side Story)", songSearchTerm: "Maria West Side Story",
                     songHint: "\"Ma-RI-a\""),
        IntervalInfo(name: "Perfect 5th", shortName: "P5", semitones: 7, letterStepOptions: [4],
                     songTitle: "Star Wars Main Theme", songSearchTerm: "Star Wars Main Theme John Williams",
                     songHint: "the opening fanfare"),
        IntervalInfo(name: "Minor 6th", shortName: "m6", semitones: 8, letterStepOptions: [5],
                     songTitle: "The Entertainer", songSearchTerm: "The Entertainer Scott Joplin",
                     songHint: "the rising sixth in the main strain"),
        IntervalInfo(name: "Major 6th", shortName: "M6", semitones: 9, letterStepOptions: [5],
                     songTitle: "My Bonnie Lies Over the Ocean", songSearchTerm: "My Bonnie Lies Over the Ocean",
                     songHint: "\"My Bon-nie\""),
        IntervalInfo(name: "Minor 7th", shortName: "m7", semitones: 10, letterStepOptions: [6],
                     songTitle: "Somewhere (West Side Story)", songSearchTerm: "Somewhere West Side Story",
                     songHint: "\"There's a place\""),
        IntervalInfo(name: "Major 7th", shortName: "M7", semitones: 11, letterStepOptions: [6],
                     songTitle: "Take On Me", songSearchTerm: "Take On Me a-ha",
                     songHint: "the chorus leap"),
        IntervalInfo(name: "Octave", shortName: "P8", semitones: 12, letterStepOptions: [7],
                     songTitle: "Over the Rainbow", songSearchTerm: "Over the Rainbow Judy Garland",
                     songHint: "\"Some-where\""),
    ]

    static func info(forSemitones semitones: Int) -> IntervalInfo? {
        all.first { $0.semitones == semitones }
    }

    static func info(named name: String) -> IntervalInfo? {
        all.first { $0.name == name }
    }
}

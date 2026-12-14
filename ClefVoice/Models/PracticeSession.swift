import Foundation
import SwiftData

@Model
final class PracticeSession {
    @Attribute(.unique) var id: UUID
    var date: Date
    /// "Single Notes", "Intervals", or "Scales"
    var mode: String
    /// "Treble" or "Bass"
    var clef: String
    var totalQuestions: Int
    var correctCount: Int
    /// Names of missed intervals/notes, e.g. ["Minor 6th", "Major 7th"]
    var missedItems: [String]

    init(id: UUID = UUID(),
         date: Date = .now,
         mode: String,
         clef: String,
         totalQuestions: Int,
         correctCount: Int,
         missedItems: [String]) {
        self.id = id
        self.date = date
        self.mode = mode
        self.clef = clef
        self.totalQuestions = totalQuestions
        self.correctCount = correctCount
        self.missedItems = missedItems
    }
}

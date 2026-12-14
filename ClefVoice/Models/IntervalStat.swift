import Foundation
import SwiftData

@Model
final class IntervalStat {
    /// Unique interval key, e.g. "Perfect 4th"
    @Attribute(.unique) var intervalName: String
    /// Distance in half steps (1-12)
    var semitones: Int
    /// Total times tested across all sessions
    var attempts: Int
    /// Total times sung accurately
    var hits: Int
    /// Cloud sync: when this row last changed (last-write-wins).
    /// The default is a value written in the declaration so SwiftData can migrate existing installs.
    var updatedAt: Date = Date(timeIntervalSince1970: 0)

    init(intervalName: String, semitones: Int, attempts: Int = 0, hits: Int = 0) {
        self.intervalName = intervalName
        self.semitones = semitones
        self.attempts = attempts
        self.hits = hits
    }

    /// 0...1, or nil when never attempted.
    var accuracy: Double? {
        attempts == 0 ? nil : Double(hits) / Double(attempts)
    }
}

import Foundation

// Shared pieces for cloud sync: the notification DataService posts, the Codable
// "DTO" structs that are written to / read from Firestore, and small helpers.
// The SwiftData @Model classes stay plain; they are never made Codable.

// MARK: - Notification

extension Notification.Name {
    /// Posted by `DataService.record` after a finished drill is saved locally.
    static let practiceSessionRecorded = Notification.Name("ClefVoice.practiceSessionRecorded")
}

enum SyncKeys {
    /// userInfo key holding the new session's `UUID`.
    static let sessionID = "sessionID"
}

// MARK: - Dates

extension Date {
    /// "Never modified" marker. Seeded rows and freshly installed apps carry this, so any real cloud data wins over them.
    static let syncEpoch = Date(timeIntervalSince1970: 0)

    /// True when `self` is later than `other` by more than 1 ms.
    /// Firestore stores timestamps with slightly less precision than `Date`, so we ignore tiny differences.
    func isNewer(than other: Date) -> Bool {
        timeIntervalSince(other) > 0.001
    }
}

// MARK: - Profile

/// Everything the user can change on their profile, minus `updatedAt`.
/// SyncService compares fingerprints to decide whether a profile change really happened.
struct ProfileFingerprint: Hashable {
    var voiceType: String
    var minMidiNote: Int
    var maxMidiNote: Int
    var currentStreak: Int
    var lastPracticeDate: Date?
    var preferredClef: String
    var showSolfege: Bool
    var selectedAIProvider: String
}

extension UserProfile {
    var fingerprint: ProfileFingerprint {
        ProfileFingerprint(voiceType: voiceType,
                           minMidiNote: minMidiNote,
                           maxMidiNote: maxMidiNote,
                           currentStreak: currentStreak,
                           lastPracticeDate: lastPracticeDate,
                           preferredClef: preferredClef,
                           showSolfege: showSolfege,
                           selectedAIProvider: selectedAIProvider)
    }
}

/// Firestore document `users/{uid}`.
struct ProfileDTO: Codable {
    var voiceType: String
    var minMidiNote: Int
    var maxMidiNote: Int
    var currentStreak: Int
    var lastPracticeDate: Date?
    var preferredClef: String
    var showSolfege: Bool
    var selectedAIProvider: String
    var updatedAt: Date

    init(_ profile: UserProfile) {
        voiceType = profile.voiceType
        minMidiNote = profile.minMidiNote
        maxMidiNote = profile.maxMidiNote
        currentStreak = profile.currentStreak
        lastPracticeDate = profile.lastPracticeDate
        preferredClef = profile.preferredClef
        showSolfege = profile.showSolfege
        selectedAIProvider = profile.selectedAIProvider
        updatedAt = profile.updatedAt
    }

    /// Copies every field onto a local profile (including `updatedAt`).
    func apply(to profile: UserProfile) {
        profile.voiceType = voiceType
        profile.minMidiNote = minMidiNote
        profile.maxMidiNote = maxMidiNote
        profile.currentStreak = currentStreak
        profile.lastPracticeDate = lastPracticeDate
        profile.preferredClef = preferredClef
        profile.showSolfege = showSolfege
        profile.selectedAIProvider = selectedAIProvider
        profile.updatedAt = updatedAt
    }
}

// MARK: - Practice session

/// Firestore document `users/{uid}/sessions/{sessionId}`. Sessions never change after they are saved.
struct SessionDTO: Codable {
    var id: String
    var date: Date
    var mode: String
    var clef: String
    var totalQuestions: Int
    var correctCount: Int
    var missedItems: [String]

    init(_ session: PracticeSession) {
        id = session.id.uuidString
        date = session.date
        mode = session.mode
        clef = session.clef
        totalQuestions = session.totalQuestions
        correctCount = session.correctCount
        missedItems = session.missedItems
    }

    /// A new local session built from a cloud copy (nil if the id isn't a valid UUID).
    func makeSession() -> PracticeSession? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        return PracticeSession(id: uuid,
                               date: date,
                               mode: mode,
                               clef: clef,
                               totalQuestions: totalQuestions,
                               correctCount: correctCount,
                               missedItems: missedItems)
    }
}

// MARK: - Interval stat

/// Firestore document `users/{uid}/intervalStats/{id}` (id = interval name with underscores, e.g. "Perfect_4th").
struct IntervalStatDTO: Codable {
    var intervalName: String
    var semitones: Int
    var attempts: Int
    var hits: Int
    var updatedAt: Date

    init(_ stat: IntervalStat) {
        intervalName = stat.intervalName
        semitones = stat.semitones
        attempts = stat.attempts
        hits = stat.hits
        updatedAt = stat.updatedAt
    }

    var documentID: String {
        intervalName.replacingOccurrences(of: " ", with: "_")
    }

    func apply(to stat: IntervalStat) {
        stat.semitones = semitones
        stat.attempts = attempts
        stat.hits = hits
        stat.updatedAt = updatedAt
    }

    func makeStat() -> IntervalStat {
        let stat = IntervalStat(intervalName: intervalName, semitones: semitones, attempts: attempts, hits: hits)
        stat.updatedAt = updatedAt
        return stat
    }
}

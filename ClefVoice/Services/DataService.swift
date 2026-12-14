import Foundation
import SwiftData

/// First-launch seeding, streak math, and saving finished drills.
enum DataService {

    // MARK: Seeding

    /// Creates the default profile (Alto, Treble, solfège on) and one IntervalStat row per interval if missing.
    static func seedIfNeeded(in context: ModelContext) {
        let profiles = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        if profiles.isEmpty {
            context.insert(UserProfile())
        }
        let stats = (try? context.fetch(FetchDescriptor<IntervalStat>())) ?? []
        let existing = Set(stats.map(\.intervalName))
        for info in IntervalInfo.all where !existing.contains(info.name) {
            context.insert(IntervalStat(intervalName: info.name, semitones: info.semitones))
        }
        try? context.save()
    }

    // MARK: Streak

    /// Call after a completed drill. Same day: unchanged. Next day: +1. Gap: resets to 1.
    static func updateStreak(_ profile: UserProfile, now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        if let last = profile.lastPracticeDate {
            let lastDay = calendar.startOfDay(for: last)
            let days = calendar.dateComponents([.day], from: lastDay, to: today).day ?? 0
            if days == 1 {
                profile.currentStreak += 1
            } else if days > 1 || profile.currentStreak == 0 {
                profile.currentStreak = 1
            }
        } else {
            profile.currentStreak = 1
        }
        profile.lastPracticeDate = now
    }

    /// The streak to *show*: it lapses to 0 if you missed yesterday and haven't practiced yet today.
    static func displayedStreak(_ profile: UserProfile?, now: Date = .now, calendar: Calendar = .current) -> Int {
        guard let profile, let last = profile.lastPracticeDate else { return 0 }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: last),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        return days <= 1 ? profile.currentStreak : 0
    }

    // MARK: Saving a drill

    static func record(_ summary: SessionSummary, in context: ModelContext) {
        let session = PracticeSession(mode: summary.mode.rawValue,
                                      clef: summary.clef.rawValue,
                                      totalQuestions: summary.totalQuestions,
                                      correctCount: summary.correctCount,
                                      missedItems: summary.missedItems)
        context.insert(session)
        let now = Date()

        let stats = (try? context.fetch(FetchDescriptor<IntervalStat>())) ?? []
        for result in summary.intervalResults {
            guard let info = IntervalInfo.info(forSemitones: result.semitones) else { continue }
            let stat: IntervalStat
            if let found = stats.first(where: { $0.intervalName == info.name }) {
                stat = found
            } else {
                stat = IntervalStat(intervalName: info.name, semitones: info.semitones)
                context.insert(stat)
            }
            stat.attempts += 1
            if result.correct { stat.hits += 1 }
            stat.updatedAt = now   // cloud sync: last-write-wins timestamp
        }

        if let profile = try? context.fetch(FetchDescriptor<UserProfile>()).first {
            updateStreak(profile)
            profile.updatedAt = now   // cloud sync: the streak changed, so stamp the profile too
        }
        try? context.save()

        // Tell SyncService (if the user is signed in) that there is new progress to upload.
        // DataService doesn't know about Firebase; it only posts this notification.
        NotificationCenter.default.post(name: .practiceSessionRecorded,
                                        object: nil,
                                        userInfo: [SyncKeys.sessionID: session.id])
    }
}

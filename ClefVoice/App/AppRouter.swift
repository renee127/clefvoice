import Foundation
import Observation

/// The four tabs, used for `TabView(selection:)` so other screens can switch tabs.
enum AppTab: Hashable {
    case practice, library, coach, profile
}

/// A question waiting to be sent to the AI Coach (from the Score Summary's "Ask AI Coach" button).
/// The `id` makes two identical questions in a row still count as two separate requests.
struct CoachHandoffRequest: Equatable {
    let id = UUID()
    let text: String
}

/// A drill the AI Coach suggested (recommend_drill tool) that the singer tapped "Start drill" on.
struct DrillRequest: Equatable {
    let id = UUID()
    let mode: PracticeMode
    /// nil = keep the clef the singer already picked on the Practice tab.
    let clef: Clef?
    /// Interval drills only: practice this one interval (semitones 1–12). nil = mixed intervals.
    let focusSemitones: Int?
}

/// Shared app navigation: which tab is showing, plus one-time hand-offs between tabs.
/// Created once in RootTabView and passed down with `.environment(router)`.
/// Screens read it with `@Environment(AppRouter.self) private var router: AppRouter?`
/// (optional, so previews and screens shown outside the tabs never crash).
@MainActor
@Observable
final class AppRouter {
    var selectedTab: AppTab = .practice

    /// Set by "Ask AI Coach"; the AI Coach screen takes it (once) and sends it.
    private(set) var pendingCoachPrompt: CoachHandoffRequest?
    /// Set by the coach's "Start drill" button; the Practice tab takes it (once) and opens the drill.
    private(set) var pendingDrill: DrillRequest?

    init() {}

    // MARK: Score Summary → AI Coach

    /// Switches to the AI Coach tab and queues `text` to be sent there.
    func askCoach(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pendingCoachPrompt = CoachHandoffRequest(text: trimmed)
        selectedTab = .coach
    }

    /// Returns the queued coach question and clears it, so it is only sent once.
    func takePendingCoachPrompt() -> CoachHandoffRequest? {
        let request = pendingCoachPrompt
        pendingCoachPrompt = nil
        return request
    }

    // MARK: AI Coach → Practice

    /// Switches to the Practice tab and queues a drill to open there.
    func startDrill(_ request: DrillRequest) {
        pendingDrill = request
        selectedTab = .practice
    }

    /// Returns the queued drill and clears it, so it only opens once.
    func takePendingDrill() -> DrillRequest? {
        let request = pendingDrill
        pendingDrill = nil
        return request
    }
}

// MARK: - The prefilled question

enum CoachHandoff {
    /// e.g. "I just finished Intervals (Treble clef) and got 3 of 5. I missed Perfect 5th up and Minor 3rd up.
    /// How can I improve?"
    static func prompt(for summary: SessionSummary) -> String {
        let mode = summary.mode.rawValue
        var text = "I just finished \(mode) (\(summary.clef.rawValue) clef) and got \(summary.correctCount) of \(summary.totalQuestions)."

        // Interval drills are all ascending, so say "up" like the drill titles do ("Perfect 5th up").
        let items: [String] = summary.missedItems.map { item in
            summary.mode == .intervals ? "\(item) up" : item
        }
        // Keep the question short if a drill had many misses; repeated items are listed once.
        var unique: [String] = []
        for item in items where !unique.contains(item) { unique.append(item) }

        if unique.isEmpty {
            text += " I didn't miss any! What should I practice next?"
        } else {
            text += " I missed \(listPhrase(unique)). How can I improve?"
        }
        return text
    }

    /// ["A"] → "A";  ["A", "B"] → "A and B";  ["A", "B", "C"] → "A, B, and C".
    static func listPhrase(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", and " + items[items.count - 1]
        }
    }
}

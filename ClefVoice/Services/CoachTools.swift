import Foundation
import SwiftData

// MARK: - Tool names and labels (#10)

/// The three tools the AI Coach can ask the app to run.
enum CoachToolName: String, CaseIterable, Sendable {
    case getVocalStats = "get_vocal_stats"
    case searchSongMnemonic = "search_song_mnemonic"
    case recommendDrill = "recommend_drill"

    /// Pill text while the tool runs.
    var runningLabel: String {
        switch self {
        case .getVocalStats: return "Checking your stats…"
        case .searchSongMnemonic: return "Searching songs…"
        case .recommendDrill: return "Picking a drill…"
        }
    }

    /// Pill text after the tool finished.
    var doneLabel: String {
        switch self {
        case .getVocalStats: return "Checked your stats"
        case .searchSongMnemonic: return "Searched songs"
        case .recommendDrill: return "Picked a drill"
        }
    }

    var symbolName: String {
        switch self {
        case .getVocalStats: return "chart.bar.fill"
        case .searchSongMnemonic: return "music.note.list"
        case .recommendDrill: return "target"
        }
    }
}

// MARK: - What the chat shows about tools

/// One activity pill ("Checking your stats…") above a coach reply.
struct CoachToolActivity: Identifiable, Equatable {
    enum Phase: Equatable {
        case running, done, failed
    }

    let id = UUID()
    /// Raw tool name, so a name the app doesn't know still gets a pill.
    let toolName: String
    var state: Phase = .running

    var tool: CoachToolName? { CoachToolName(rawValue: toolName) }

    var label: String {
        guard let tool else { return state == .running ? "Working…" : "Used a tool" }
        switch state {
        case .running: return tool.runningLabel
        case .done: return tool.doneLabel
        case .failed: return tool.doneLabel + " (no result)"
        }
    }

    var symbolName: String {
        if state == .failed { return "exclamationmark.circle" }
        return tool?.symbolName ?? "wrench.and.screwdriver"
    }
}

/// A drill picked by recommend_drill, shown as a small card with a "Start drill" button.
struct CoachDrillSuggestion: Equatable {
    let mode: PracticeMode
    let clef: Clef
    /// Interval names to work on, weakest first (may be empty).
    let targetIntervals: [String]
    /// Interval drills: the single interval the drill repeats. nil = mixed intervals.
    let focusSemitones: Int?
    /// One-line reason, e.g. "Lowest accuracy: Minor 6th (40%)".
    let reason: String

    var title: String {
        if mode == .intervals, let focusSemitones, let info = IntervalInfo.info(forSemitones: focusSemitones) {
            return "\(info.name) drill"
        }
        return "\(mode.rawValue) drill"
    }

    var drillRequest: DrillRequest {
        DrillRequest(mode: mode, clef: clef, focusSemitones: focusSemitones)
    }
}

// MARK: - Tool definitions sent to the model

enum CoachTools {
    /// Most tool rounds per question. After this the model is asked to answer in text.
    static let maxRounds = 4

    /// OpenAI-style `tools` array.
    static let definitions: [JSONValue] = [
        function(name: CoachToolName.getVocalStats.rawValue,
                 description: "Get this singer's saved ClefVoice data: voice type and range preset, preferred clef, practice streak, per-interval accuracy (from interval drills), and their most recent practice sessions. Call this before giving personalized advice.",
                 properties: [:],
                 required: []),
        function(name: CoachToolName.searchSongMnemonic.rawValue,
                 description: "Find a well-known song that opens with a given interval (a mnemonic), from ClefVoice's interval library, plus a matching track from the iTunes catalog. Use it instead of guessing song examples.",
                 properties: [
                    "interval": .object([
                        "type": .string("string"),
                        "description": .string("Interval name, e.g. \"Perfect 5th\", \"Minor 3rd\", \"Tritone\", \"Octave\", or a short name like \"P5\" or \"m3\".")
                    ]),
                    "direction": .object([
                        "type": .string("string"),
                        "enum": .array([.string("ascending"), .string("descending")]),
                        "description": .string("Optional. ClefVoice's library has ascending mnemonics.")
                    ])
                 ],
                 required: ["interval"]),
        function(name: CoachToolName.recommendDrill.rawValue,
                 description: "Recommend a ClefVoice practice drill (practice mode, clef, and target intervals) based on the singer's weakest accuracies. The app shows the drill with a Start button.",
                 properties: [
                    "focus": .object([
                        "type": .string("string"),
                        "description": .string("Optional. A practice mode (\"Single Notes\", \"Intervals\", \"Scales\") or an interval name to focus on.")
                    ])
                 ],
                 required: [])
    ]

    private static func function(name: String, description: String,
                                 properties: [String: JSONValue], required: [String]) -> JSONValue {
        .object([
            "type": .string("function"),
            "function": .object([
                "name": .string(name),
                "description": .string(description),
                "parameters": .object([
                    "type": .string("object"),
                    "properties": .object(properties),
                    "required": .array(required.map { .string($0) })
                ])
            ])
        ])
    }
}

// MARK: - Reading tool calls from a reply

/// One tool request from the model, read from the raw `tool_calls` JSON.
struct CoachToolCall: Equatable, Sendable {
    let id: String
    let name: String
    /// Parsed `function.arguments` (sent by OpenAI as a JSON *string*; some providers send an object).
    let arguments: [String: JSONValue]

    func string(_ key: String) -> String? {
        if case .string(let value)? = arguments[key] {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if case .number(let value)? = arguments[key] {
            return String(Int(value))
        }
        return nil
    }

    /// Reads every usable call in a `tool_calls` array. Calls without a function name are skipped.
    static func parse(_ raw: [JSONValue]?) -> [CoachToolCall] {
        guard let raw else { return [] }
        var calls: [CoachToolCall] = []
        for (index, item) in raw.enumerated() {
            guard case .object(let object) = item,
                  case .object(let function)? = object["function"],
                  case .string(let name)? = function["name"], !name.isEmpty else { continue }
            var id = localID(index)
            if case .string(let rawID)? = object["id"], !rawID.isEmpty { id = rawID }
            calls.append(CoachToolCall(id: id, name: name, arguments: parseArguments(function["arguments"])))
        }
        return calls
    }

    /// Id used when a provider leaves `id` out of a tool call.
    static func localID(_ index: Int) -> String { "clefvoice_call_\(index)" }

    /// The raw `tool_calls` to echo back in the assistant message: unchanged, except a missing `id`
    /// (or `type`) is filled in, so each `role: "tool"` result can point at its call.
    static func echoed(_ raw: [JSONValue]?) -> [JSONValue]? {
        guard let raw else { return nil }
        return raw.enumerated().map { index, item in
            guard case .object(var object) = item else { return item }
            if case .string(let rawID)? = object["id"], !rawID.isEmpty {
                // keep the provider's id exactly
            } else {
                object["id"] = .string(localID(index))
            }
            if object["type"] == nil { object["type"] = .string("function") }
            return .object(object)
        }
    }

    static func parseArguments(_ value: JSONValue?) -> [String: JSONValue] {
        switch value {
        case .object(let object)?:
            return object
        case .string(let text)?:
            guard let data = text.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([String: JSONValue].self, from: data) else { return [:] }
            return decoded
        default:
            return [:]
        }
    }
}

// MARK: - Running the tools on the device

/// Runs the coach's tools against the on-device SwiftData store and the iTunes Search API.
@MainActor
struct CoachToolbox {
    let context: ModelContext?
    var itunes = ITunesService()

    struct Output {
        /// JSON text sent back to the model as the `tool` message content.
        let json: String
        let succeeded: Bool
        /// Set by recommend_drill so the chat can show a drill card.
        let drill: CoachDrillSuggestion?
    }

    func run(_ call: CoachToolCall) async -> Output {
        guard let tool = CoachToolName(rawValue: call.name) else {
            return Output(json: Self.encode(.object(["error": .string("Unknown tool \(call.name).")])),
                          succeeded: false, drill: nil)
        }
        switch tool {
        case .getVocalStats:
            return vocalStats()
        case .searchSongMnemonic:
            return await songMnemonic(interval: call.string("interval"), direction: call.string("direction"))
        case .recommendDrill:
            return recommendDrill(focus: call.string("focus"))
        }
    }

    // MARK: get_vocal_stats

    private func vocalStats() -> Output {
        guard let context else { return Self.noData }
        let profile = (try? context.fetch(FetchDescriptor<UserProfile>()))?.first
        let stats = sortedStats(context)

        var sessionsDescriptor = FetchDescriptor<PracticeSession>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        sessionsDescriptor.fetchLimit = 5
        let sessions = (try? context.fetch(sessionsDescriptor)) ?? []

        var result: [String: JSONValue] = [:]
        if let profile {
            result["voice_type"] = .string(profile.voice.rawValue)
            result["vocal_range_preset"] = .string(profile.voice.rangeLabel)
            result["range_midi"] = .object(["low": .number(Double(profile.midiRange.lowerBound)),
                                            "high": .number(Double(profile.midiRange.upperBound))])
            result["clef"] = .string(profile.clef.rawValue)
            result["solfege_labels"] = .bool(profile.showSolfege)
            result["streak_days"] = .number(Double(DataService.displayedStreak(profile)))
            if let last = profile.lastPracticeDate {
                result["last_practice"] = .string(Self.dayString(last))
            }
        } else {
            result["note"] = .string("No profile saved yet.")
        }

        result["interval_accuracy"] = .array(stats.map { stat in
            var row: [String: JSONValue] = [
                "interval": .string(stat.intervalName),
                "semitones": .number(Double(stat.semitones)),
                "attempts": .number(Double(stat.attempts)),
                "hits": .number(Double(stat.hits))
            ]
            if let accuracy = stat.accuracy {
                row["accuracy_percent"] = .number((accuracy * 100).rounded())
            } else {
                row["accuracy_percent"] = .null
            }
            return .object(row)
        })

        result["recent_sessions"] = .array(sessions.map { session in
            .object([
                "date": .string(Self.dayString(session.date)),
                "mode": .string(session.mode),
                "clef": .string(session.clef),
                "score": .string("\(session.correctCount) of \(session.totalQuestions)"),
                "missed": .array(session.missedItems.map { .string($0) })
            ])
        })
        return Output(json: Self.encode(.object(result)), succeeded: true, drill: nil)
    }

    // MARK: search_song_mnemonic

    private func songMnemonic(interval: String?, direction: String?) async -> Output {
        guard let interval, let info = IntervalMatcher.info(for: interval) else {
            let names = IntervalInfo.all.map { JSONValue.string($0.name) }
            return Output(json: Self.encode(.object([
                "error": .string("Unknown interval \"\(interval ?? "")\"."),
                "known_intervals": .array(names)
            ])), succeeded: false, drill: nil)
        }

        var result: [String: JSONValue] = [
            "interval": .string(info.name),
            "short_name": .string(info.shortName),
            "semitones": .number(Double(info.semitones)),
            "direction": .string("ascending"),
            "mnemonic_song": .string(info.songTitle),
            "where_in_song": .string(info.songHint)
        ]
        if let direction, direction.lowercased().hasPrefix("desc") || direction.lowercased() == "down" {
            result["note"] = .string("ClefVoice's library only has ascending mnemonics; this song rises by a \(info.name).")
        }

        do {
            let track = try await itunes.firstTrack(for: info.songSearchTerm)
            var itunesInfo: [String: JSONValue] = [:]
            if let name = track.trackName { itunesInfo["title"] = .string(name) }
            if let artist = track.artistName { itunesInfo["artist"] = .string(artist) }
            itunesInfo["has_preview"] = .bool(track.previewURL != nil)
            result["itunes_track"] = .object(itunesInfo)
        } catch is CancellationError {
            result["itunes_track"] = .null
        } catch {
            // The library mnemonic is still useful without iTunes (for example, offline).
            result["itunes_error"] = .string(error.localizedDescription)
        }
        return Output(json: Self.encode(.object(result)), succeeded: true, drill: nil)
    }

    // MARK: recommend_drill

    private func recommendDrill(focus: String?) -> Output {
        let profile = context.flatMap { (try? $0.fetch(FetchDescriptor<UserProfile>()))?.first }
        let clef = profile?.clef ?? .treble
        let stats = context.map(sortedStats) ?? []

        // Weakest first: lowest accuracy among intervals practiced at least once.
        let practiced = stats.filter { $0.attempts > 0 }
            .sorted { ($0.accuracy ?? 0, -$0.attempts) < ($1.accuracy ?? 0, -$1.attempts) }
        let neverPracticed = stats.filter { $0.attempts == 0 }

        var mode: PracticeMode = .intervals
        var focusSemitones: Int?
        var targets: [String] = []
        var reason = ""

        let focusText = focus?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let focusMode = Self.practiceMode(in: focusText)

        if !focusText.isEmpty, focusMode == nil, let info = IntervalMatcher.info(for: focusText) {
            mode = .intervals
            focusSemitones = info.semitones
            targets = [info.name]
            if let stat = stats.first(where: { $0.semitones == info.semitones }), let accuracy = stat.accuracy {
                reason = "You asked for \(info.name); your accuracy is \(Int((accuracy * 100).rounded()))%."
            } else {
                reason = "You asked for \(info.name)."
            }
        } else if let focusMode, focusMode != .intervals {
            mode = focusMode
            targets = Array(practiced.prefix(3).map(\.intervalName))
            reason = "You asked for \(focusMode.rawValue)."
        } else if let weakest = practiced.first, let accuracy = weakest.accuracy, accuracy < 0.9 {
            mode = .intervals
            focusSemitones = weakest.semitones
            targets = Array(practiced.prefix(3).map(\.intervalName))
            reason = "Lowest accuracy: \(weakest.intervalName) (\(Int((accuracy * 100).rounded()))%)."
        } else if !practiced.isEmpty {
            mode = .intervals
            targets = Array(neverPracticed.prefix(3).map(\.intervalName))
            reason = targets.isEmpty
                ? "Your interval accuracy is strong (90%+). A mixed interval drill keeps it sharp."
                : "Your practiced intervals are strong. Try some you haven't sung yet."
        } else {
            mode = .singleNotes
            reason = "No interval results yet. Start with Single Notes to warm up, then try Intervals."
        }

        let suggestion = CoachDrillSuggestion(mode: mode, clef: clef, targetIntervals: targets,
                                              focusSemitones: focusSemitones, reason: reason)
        var result: [String: JSONValue] = [
            "practice_mode": .string(mode.rawValue),
            "clef": .string(clef.rawValue),
            "target_intervals": .array(targets.map { .string($0) }),
            "reason": .string(reason),
            "app_note": .string("The app shows this drill as a card with a Start drill button under your reply.")
        ]
        if let focusSemitones, let info = IntervalInfo.info(forSemitones: focusSemitones) {
            result["drill_repeats_interval"] = .string(info.name)
        }
        return Output(json: Self.encode(.object(result)), succeeded: true, drill: suggestion)
    }

    // MARK: Helpers

    /// "Scales", "scale practice", "single notes", "intervals" → the matching practice mode, else nil.
    private static func practiceMode(in text: String) -> PracticeMode? {
        let lower = text.lowercased()
        guard !lower.isEmpty else { return nil }
        if let exact = PracticeMode.allCases.first(where: { lower.contains($0.rawValue.lowercased()) }) {
            return exact
        }
        if lower.contains("scale") { return .scales }
        if lower.contains("single") || lower == "notes" || lower == "note" { return .singleNotes }
        if lower == "interval" || lower == "intervals" { return .intervals }
        return nil
    }

    private func sortedStats(_ context: ModelContext) -> [IntervalStat] {
        let stats = (try? context.fetch(FetchDescriptor<IntervalStat>())) ?? []
        return stats.sorted { $0.semitones < $1.semitones }
    }

    private static var noData: Output {
        Output(json: encode(.object(["error": .string("The singer's data isn't available right now.")])),
               succeeded: false, drill: nil)
    }

    private static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    static func encode(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }
}

// MARK: - Matching interval names the model sends

enum IntervalMatcher {
    /// Accepts "Perfect 5th", "perfect fifth", "P5", "m3", "minor third up", "augmented 4th", "7" (semitones)…
    static func info(for raw: String) -> IntervalInfo? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Short names are case-sensitive: m3 (minor) vs M3 (major).
        if let exact = IntervalInfo.all.first(where: { $0.shortName == text }) { return exact }
        if let semitones = Int(text) { return IntervalInfo.info(forSemitones: semitones) }

        var lower = " " + text.lowercased() + " "
        for word in [" up ", " down ", " ascending ", " descending ", " interval "] {
            lower = lower.replacingOccurrences(of: word, with: " ")
        }
        let words: [(String, String)] = [
            ("second", "2nd"), ("third", "3rd"), ("fourth", "4th"), ("fifth", "5th"),
            ("sixth", "6th"), ("seventh", "7th"), ("eighth", "octave"), ("perfect octave", "octave")
        ]
        for (word, number) in words {
            lower = lower.replacingOccurrences(of: word, with: number)
        }
        lower = lower.trimmingCharacters(in: .whitespaces)

        if let named = IntervalInfo.all.first(where: { $0.name.lowercased() == lower }) { return named }
        if lower.contains("tritone") || lower.contains("augmented 4th") || lower.contains("diminished 5th") {
            return IntervalInfo.info(forSemitones: 6)
        }
        if lower.contains("octave") || lower == "p8" || lower == "8ve" { return IntervalInfo.info(forSemitones: 12) }
        if lower == "p4" { return IntervalInfo.info(forSemitones: 5) }
        if lower == "p5" { return IntervalInfo.info(forSemitones: 7) }
        if lower == "half step" { return IntervalInfo.info(forSemitones: 1) }
        if lower == "whole step" { return IntervalInfo.info(forSemitones: 2) }
        // Last try: a name inside a longer phrase ("the minor 6th leap").
        return IntervalInfo.all.first { lower.contains($0.name.lowercased()) }
    }
}

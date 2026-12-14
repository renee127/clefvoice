import Foundation
import SwiftData

@Model
final class UserProfile {
    @Attribute(.unique) var id: UUID
    /// "Soprano", "Alto", "Tenor", or "Bass"
    var voiceType: String
    /// Lowest comfortable MIDI pitch (e.g. 53 for F3)
    var minMidiNote: Int
    /// Highest comfortable MIDI pitch (e.g. 74 for D5)
    var maxMidiNote: Int
    /// Consecutive days with at least one completed drill
    var currentStreak: Int
    var lastPracticeDate: Date?
    /// "Treble" or "Bass"
    var preferredClef: String
    var showSolfege: Bool
    /// "FAU LLM", "ChatGPT", or "Gemini" (used in Sprint 2)
    var selectedAIProvider: String
    /// Cloud sync: when any synced field last changed (last-write-wins).
    /// The default is a value written in the declaration so SwiftData can migrate existing installs.
    var updatedAt: Date = Date(timeIntervalSince1970: 0)

    init(id: UUID = UUID(),
         voiceType: String = VoiceType.alto.rawValue,
         minMidiNote: Int = VoiceType.alto.range.lowerBound,
         maxMidiNote: Int = VoiceType.alto.range.upperBound,
         currentStreak: Int = 0,
         lastPracticeDate: Date? = nil,
         preferredClef: String = Clef.treble.rawValue,
         showSolfege: Bool = true,
         selectedAIProvider: String = "FAU LLM") {
        self.id = id
        self.voiceType = voiceType
        self.minMidiNote = minMidiNote
        self.maxMidiNote = maxMidiNote
        self.currentStreak = currentStreak
        self.lastPracticeDate = lastPracticeDate
        self.preferredClef = preferredClef
        self.showSolfege = showSolfege
        self.selectedAIProvider = selectedAIProvider
    }
}

extension UserProfile {
    var voice: VoiceType {
        get { VoiceType(rawValue: voiceType) ?? .alto }
        set {
            voiceType = newValue.rawValue
            minMidiNote = newValue.range.lowerBound
            maxMidiNote = newValue.range.upperBound
        }
    }

    /// AI Coach provider (#11). Stored as text ("FAU LLM", "ChatGPT", "Gemini") so old installs
    /// and cloud copies keep working; unknown text reads as FAU LLM.
    var aiProvider: LLMProvider {
        get { LLMProvider.from(storedValue: selectedAIProvider) }
        set { selectedAIProvider = newValue.rawValue }
    }

    var clef: Clef {
        get { Clef(rawValue: preferredClef) ?? .treble }
        set { preferredClef = newValue.rawValue }
    }

    /// Sounding range used to build drills.
    var midiRange: ClosedRange<Int> {
        let low = min(minMidiNote, maxMidiNote)
        let high = max(minMidiNote, maxMidiNote)
        return low...high
    }
}

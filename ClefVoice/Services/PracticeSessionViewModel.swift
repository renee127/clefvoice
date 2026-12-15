import Foundation
import Observation

enum MicStatus: Equatable {
    case unknown, granted, denied
}

/// Runs one drill: plays the reference tone, listens to the singer, grades each note, and builds the summary.
@MainActor
@Observable
final class PracticeSessionViewModel {

    // MARK: Configuration
    let mode: PracticeMode
    let clef: Clef
    let showSolfege: Bool
    let prompts: [DrillPrompt]
    /// Pacing (Practice tab → PACING). true = after grading, move on automatically after a short pause
    /// (the original behavior). false = "Wait for Next": after the last sung note of each prompt (a note,
    /// an interval, or a whole scale) is graded, stop and show Next / Try again until the singer taps one.
    /// Notes inside a prompt (e.g. the notes of a scale) always move along automatically.
    let autoAdvance: Bool

    // MARK: Observable state (drives the UI)
    private(set) var promptIndex = 0
    private(set) var targetCursor = 0                    // which *sung* note within the prompt
    private(set) var grades: [[NoteGrade]]               // per prompt, per staff note
    private(set) var liveCents: Double?                  // offset from the current target, nil when not singing
    private(set) var liveNoteName: String?               // what the mic is hearing, e.g. "G4"
    private(set) var holdProgress: Double = 0            // 0...1 toward the 0.4 s lock-in
    private(set) var timeFraction: Double = 1            // 1 → 0 countdown for the current note
    private(set) var isListening = false
    private(set) var isPlayingTone = false
    private(set) var micStatus: MicStatus = .unknown
    private(set) var errorMessage: String?
    private(set) var summary: SessionSummary?
    /// Wait-for-Next mode only: true after the last sung note of a prompt is graded, until the singer taps
    /// Next or Try again. The prompt's graded notes keep their green/red colors on the staff while this is true.
    private(set) var awaitingNext = false

    /// Called once when the drill finishes (the view uses it to save to SwiftData).
    @ObservationIgnored var onFinish: ((SessionSummary) -> Void)?

    // MARK: Internals
    @ObservationIgnored private let detector = PitchDetector()
    @ObservationIgnored private let tonePlayer = TonePlayer()
    @ObservationIgnored private var readingTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    @ObservationIgnored private var toneTask: Task<Void, Never>?
    @ObservationIgnored private var holdStart: Date?
    @ObservationIgnored private var lastVoiced = Date.distantPast
    @ObservationIgnored private var ignoreReadingsUntil = Date.distantPast
    @ObservationIgnored private var noteElapsed: Double = 0
    @ObservationIgnored private var isAdvancing = false
    /// Whether the mic was on when we paused to wait for Next. Kept for reference only: after Next or
    /// Try again the mic now stays off until the singer taps Sing.
    @ObservationIgnored private var resumeListeningAfterPause = false
    /// Set by shutdown() so a delayed "turn the mic back on" task can't restart the mic after the drill closes.
    @ObservationIgnored private var isShutDown = false

    init(mode: PracticeMode, clef: Clef, showSolfege: Bool, range: ClosedRange<Int>, focusSemitones: Int? = nil,
         autoAdvance: Bool = true) {
        self.mode = mode
        self.clef = clef
        self.showSolfege = showSolfege
        self.autoAdvance = autoAdvance
        let drill = DrillGenerator.make(mode: mode, clef: clef, range: range, focusSemitones: focusSemitones)
        self.prompts = drill
        self.grades = drill.map { prompt in
            prompt.notes.indices.map { prompt.targetIndices.contains($0) ? NoteGrade.pending : NoteGrade.given }
        }
        refreshMicStatus()
    }

    // MARK: Derived

    var isFinished: Bool { summary != nil }

    var currentPrompt: DrillPrompt { prompts[min(promptIndex, prompts.count - 1)] }

    var progressLabel: String { "\(mode.rawValue) \(min(promptIndex + 1, prompts.count))/\(prompts.count)" }

    var transpositionNote: String? { Transposition.describe(shift: currentPrompt.writtenShift) }

    /// "Do = C4" style caption for movable-do solfège.
    var doCaption: String { "Do = \(currentPrompt.tonic.name)" }

    /// True when the current prompt is the last one, so (while waiting) the Next button becomes "Finish"
    /// and leads to the score summary.
    var isAtLastPrompt: Bool { promptIndex + 1 >= prompts.count }

    /// True when the current sung note (the one just graded, while waiting) is the last sung note of its prompt.
    private var isLastSungNoteOfPrompt: Bool {
        targetCursor + 1 >= currentPrompt.targetIndices.count
    }

    /// How many sung notes the current prompt has (1 for single notes and intervals, 8 for scales).
    var currentPromptSungNoteCount: Int { currentPrompt.targetIndices.count }

    /// How many sung notes of the current prompt were hit.
    var currentPromptHitCount: Int {
        let index = min(promptIndex, grades.count - 1)
        return currentPrompt.targetIndices.filter { grades[index][$0] == .hit }.count
    }

    /// Whether the current prompt counts as correct (same rule the score summary uses).
    var isCurrentPromptCorrect: Bool { promptCorrect(min(promptIndex, prompts.count - 1)) }

    private var currentTargetStaffIndex: Int? {
        let targets = currentPrompt.targetIndices
        return targetCursor < targets.count ? targets[targetCursor] : nil
    }

    /// The sounding pitch the singer is aiming for right now.
    var currentTarget: Pitch? {
        currentTargetStaffIndex.map { currentPrompt.notes[$0] }
    }

    /// Notes for `StaffView`, converted to written pitch and tagged with grade colors.
    var staffNotes: [StaffNote] {
        let prompt = currentPrompt
        let row = grades[min(promptIndex, grades.count - 1)]
        return prompt.notes.enumerated().map { index, pitch in
            var grade = row[index]
            if grade == .pending, index == currentTargetStaffIndex, !isFinished { grade = .active }
            return StaffNote(id: index,
                             pitch: pitch.shifted(octaves: prompt.writtenShift / 12),
                             solfege: MusicTheory.solfege(midi: pitch.midi, tonicMidi: prompt.tonic.midi),
                             grade: grade)
        }
    }

    // MARK: Microphone

    func refreshMicStatus() {
        switch MicPermission.current {
        case .granted: micStatus = .granted
        case .denied: micStatus = .denied
        case .undetermined: micStatus = .unknown
        }
    }

    func toggleListening() async {
        if isListening { stopListening() } else { await startListening() }
    }

    func startListening() async {
        // While waiting for Next, the mic stays off so a stray sound can't change the result.
        guard !isListening, !isFinished, !awaitingNext, !isShutDown else { return }
        errorMessage = nil

        if MicPermission.current == .undetermined {
            _ = await MicPermission.request()
        }
        refreshMicStatus()
        guard micStatus == .granted else { return }

        do {
            let stream = try detector.start()
            isListening = true
            readingTask = Task { [weak self] in
                for await reading in stream {
                    guard let self else { return }
                    self.handle(reading)
                }
            }
            startTicking()
        } catch {
            errorMessage = "Couldn't start the microphone: \(error.localizedDescription)"
            isListening = false
        }
    }

    func stopListening() {
        detector.stop()
        readingTask?.cancel()
        readingTask = nil
        tickTask?.cancel()
        tickTask = nil
        isListening = false
        liveCents = nil
        liveNoteName = nil
        holdStart = nil
        holdProgress = 0
    }

    // MARK: Tone playback

    func playReference() { playTone(currentPrompt.tonic) }

    /// Hint: hear the note you're supposed to sing.
    func playTarget() {
        if let target = currentTarget { playTone(target) }
    }

    private func playTone(_ pitch: Pitch) {
        toneTask?.cancel()
        isPlayingTone = true
        holdStart = nil
        holdProgress = 0
        // The mic would "hear" the speaker, so ignore readings while the tone plays (plus a short tail).
        ignoreReadingsUntil = Date().addingTimeInterval(1.5)
        tonePlayer.play(frequency: pitch.frequency, duration: 1.0)
        toneTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.15))
            guard let self, !Task.isCancelled else { return }
            self.isPlayingTone = false
            self.ignoreReadingsUntil = Date().addingTimeInterval(0.3)
        }
    }

    // MARK: Grading

    private func handle(_ reading: PitchReading?) {
        guard !isFinished, !isAdvancing, !isPlayingTone, Date() >= ignoreReadingsUntil,
              let target = currentTarget else { return }

        guard let reading else {
            // Unvoiced. Allow ~0.25 s of dropout (consonants, breaths) before resetting the hold timer.
            if Date().timeIntervalSince(lastVoiced) > 0.25 {
                liveCents = nil
                liveNoteName = nil
                holdStart = nil
                holdProgress = 0
            }
            return
        }

        lastVoiced = Date()
        liveNoteName = reading.noteName
        let cents = MusicTheory.centsOff(sungMidi: reading.midi,
                                         targetMidi: target.midi,
                                         octaveForgiving: GradingConfig.octaveForgiving)
        liveCents = cents

        if abs(cents) <= GradingConfig.toleranceCents {
            let start = holdStart ?? Date()
            holdStart = start
            let held = Date().timeIntervalSince(start)
            holdProgress = min(1, held / GradingConfig.holdDuration)
            if held >= GradingConfig.holdDuration { grade(hit: true) }
        } else {
            holdStart = nil
            holdProgress = 0
        }
    }

    private func startTicking() {
        tickTask?.cancel()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                if self.isAdvancing || self.isPlayingTone || self.isFinished { continue }
                self.noteElapsed += 0.1
                self.timeFraction = max(0, 1 - self.noteElapsed / GradingConfig.noteTimeLimit)
                if self.noteElapsed >= GradingConfig.noteTimeLimit { self.grade(hit: false) }
            }
        }
    }

    /// Skip button: counts as a miss.
    func skip() {
        guard !awaitingNext else { return }
        grade(hit: false)
    }

    /// Simulator helper: mark the current note correct without a microphone.
    func simulateHit() {
        guard !awaitingNext else { return }
        grade(hit: true)
    }

    private func grade(hit: Bool) {
        guard !isAdvancing, !isFinished, !awaitingNext, let staffIndex = currentTargetStaffIndex else { return }
        isAdvancing = true
        grades[promptIndex][staffIndex] = hit ? .hit : .miss
        holdStart = nil
        holdProgress = hit ? 1 : 0

        advanceTask?.cancel()
        if !autoAdvance && isLastSungNoteOfPrompt {
            // Wait for Next, end of a prompt (note / interval / whole scale):
            // keep the result on screen and stop listening until the singer chooses.
            advanceTask = nil
            pauseForNext()
        } else {
            // Auto-advance, or still inside a prompt (e.g. the next note of a scale).
            advanceTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(GradingConfig.advanceDelay))
                guard let self, !Task.isCancelled else { return }
                self.advance()
            }
        }
    }

    // MARK: Wait-for-Next pacing

    private func pauseForNext() {
        resumeListeningAfterPause = isListening
        let hold = holdProgress          // stopListening() clears the hold bar; keep it so a hit still shows full
        stopListening()
        holdProgress = hold
        awaitingNext = true
    }

    /// Next button (Wait for Next): move to the next prompt, or finish to the summary after the last one.
    func next() {
        guard awaitingNext, !isFinished else { return }
        awaitingNext = false
        advance()                       // clears isAdvancing; moves to the next prompt, or finishes the drill
        // Wait for Next: the next prompt is shown, but the mic stays off until the singer taps Sing.
        resumeListeningAfterPause = false
    }

    /// Try again button (Wait for Next): redo the whole current prompt from its first sung note.
    /// For scales that means the whole scale; for single notes and intervals, that one sung note.
    ///
    /// Scoring: only the latest attempt counts. Every sung note of this prompt goes back to pending, so the
    /// new attempt replaces the earlier grades. Other prompts keep their grades.
    func tryAgain() {
        guard awaitingNext, !isFinished else { return }
        awaitingNext = false
        isAdvancing = false
        advanceTask?.cancel()
        advanceTask = nil
        for staffIndex in currentPrompt.targetIndices {
            grades[promptIndex][staffIndex] = .pending
        }
        targetCursor = 0
        holdStart = nil
        holdProgress = 0
        liveCents = nil
        liveNoteName = nil
        noteElapsed = 0
        timeFraction = 1
        // Hear the prompt's reference ("Do") again. The mic stays off until the singer taps Sing.
        playReference()
        resumeListeningAfterPause = false
    }

    /// Wait for Next: true while a prompt is on screen but the singer hasn't tapped Sing yet
    /// (the first prompt, after Next, after Try again, or after tapping Stop). The view shows
    /// "Tap Sing when you're ready." Always false in Auto-advance, and while waiting for Next.
    var waitingForSing: Bool {
        !autoAdvance && !isListening && !awaitingNext && !isFinished
    }

    private func advance() {
        isAdvancing = false
        holdProgress = 0
        liveCents = nil
        noteElapsed = 0
        timeFraction = 1
        targetCursor += 1
        if targetCursor >= currentPrompt.targetIndices.count {
            targetCursor = 0
            if promptIndex + 1 >= prompts.count {
                finish()
                return
            }
            promptIndex += 1
        }
    }

    // MARK: Finishing

    /// A prompt is correct when every sung note was hit — or, for scales, at least 75% of them.
    private func promptCorrect(_ index: Int) -> Bool {
        let prompt = prompts[index]
        let hits = prompt.targetIndices.filter { grades[index][$0] == .hit }.count
        if prompt.targetIndices.count == 1 { return hits == 1 }
        return Double(hits) / Double(prompt.targetIndices.count) >= 0.75
    }

    private func finish() {
        stopListening()
        tonePlayer.stop()

        var correct = 0
        var missed: [String] = []
        var intervalResults: [IntervalResult] = []
        for index in prompts.indices {
            let ok = promptCorrect(index)
            if ok { correct += 1 } else { missed.append(prompts[index].missLabel) }
            if let semitones = prompts[index].intervalSemitones {
                intervalResults.append(IntervalResult(semitones: semitones, correct: ok))
            }
        }
        let result = SessionSummary(mode: mode, clef: clef, totalQuestions: prompts.count,
                                    correctCount: correct, missedItems: missed,
                                    intervalResults: intervalResults)
        summary = result
        onFinish?(result)
    }

    /// Cancel everything (view disappeared or user tapped X).
    func shutdown() {
        stopListening()
        tonePlayer.stop()
        toneTask?.cancel()
        advanceTask?.cancel()
        advanceTask = nil
        isPlayingTone = false
        awaitingNext = false
        resumeListeningAfterPause = false
        isShutDown = true
    }
}

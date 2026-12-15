import Foundation
import Observation

/// Runs the "Find my range" calibration: listens to the microphone, locks in the lowest and then the
/// highest note the singer holds steady, and builds the result.
@MainActor
@Observable
final class RangeCalibrationViewModel {

    enum Step: Equatable {
        case lowest, highest, result
    }

    // MARK: Observable state (drives the UI)
    private(set) var step: Step = .lowest
    private(set) var isListening = false
    private(set) var micStatus: MicStatus = .unknown
    private(set) var errorMessage: String?
    /// What the mic is hearing right now, e.g. "G3" (nil = nothing clear).
    private(set) var liveNoteName: String?
    /// Offset from that note in cents (-50 ... +50).
    private(set) var liveCents: Double?
    /// 0...1 toward locking the note in.
    private(set) var holdProgress: Double = 0
    private(set) var lowestMidi: Int?
    private(set) var highestMidi: Int?

    // MARK: Internals
    @ObservationIgnored private let detector = PitchDetector()
    @ObservationIgnored private var readingTask: Task<Void, Never>?
    @ObservationIgnored private var tracker = NoteHoldTracker()
    /// Set by shutdown() so a pending permission prompt can't turn the mic on after the sheet closes.
    @ObservationIgnored private var isShutDown = false

    init() {
        refreshMicStatus()
    }

    // MARK: Derived

    /// The note locked in for the current step, if any.
    var capturedMidi: Int? {
        switch step {
        case .lowest: return lowestMidi
        case .highest: return highestMidi
        case .result: return nil
        }
    }

    /// The measured range (only on the result step).
    var result: CalibratedRange? {
        guard step == .result, let low = lowestMidi, let high = highestMidi else { return nil }
        return RangeCalibration.evaluate(low: low, high: high)
    }

    // MARK: Microphone

    func refreshMicStatus() {
        switch MicPermission.current {
        case .granted: micStatus = .granted
        case .denied: micStatus = .denied
        case .undetermined: micStatus = .unknown
        }
    }

    func startListening() async {
        guard !isListening, !isShutDown, step != .result, capturedMidi == nil else { return }
        errorMessage = nil

        if MicPermission.current == .undetermined {
            _ = await MicPermission.request()
        }
        refreshMicStatus()
        // Check again: the sheet may have closed, or another call may have started the mic, while we waited.
        guard !isListening, !isShutDown, step != .result, capturedMidi == nil, micStatus == .granted else { return }

        do {
            tracker.reset()
            holdProgress = 0
            let stream = try detector.start()
            isListening = true
            readingTask?.cancel()
            readingTask = Task { [weak self] in
                for await reading in stream {
                    guard let self else { return }
                    self.handle(reading)
                }
            }
        } catch {
            errorMessage = "Couldn't start the microphone: \(error.localizedDescription)"
            isListening = false
        }
    }

    func stopListening() {
        detector.stop()
        readingTask?.cancel()
        readingTask = nil
        isListening = false
        liveNoteName = nil
        liveCents = nil
        holdProgress = 0
        tracker.reset()
    }

    /// The app went to the background: turn the mic off (the singer taps Start listening to continue).
    func pauseListening() {
        if isListening { stopListening() }
    }

    /// Call when the sheet closes. The mic is off afterwards and stays off.
    func shutdown() {
        isShutDown = true
        stopListening()
    }

    // MARK: Steps

    /// Throw away the note for this step and listen again.
    func redoStep() async {
        stopListening()
        switch step {
        case .lowest: lowestMidi = nil
        case .highest: highestMidi = nil
        case .result: break
        }
        await startListening()
    }

    /// Start over from the lowest note.
    func redoAll() async {
        stopListening()
        lowestMidi = nil
        highestMidi = nil
        step = .lowest
        await startListening()
    }

    /// After a note is locked in: lowest -> highest -> result.
    func continueToNext() async {
        switch step {
        case .lowest:
            guard lowestMidi != nil else { return }
            step = .highest
            await startListening()
        case .highest:
            guard highestMidi != nil else { return }
            step = .result
        case .result:
            break
        }
    }

    // MARK: Readings

    private func handle(_ reading: PitchReading?) {
        guard isListening, step != .result, capturedMidi == nil else { return }

        if let reading, reading.rms >= tracker.minimumRMS {
            liveNoteName = reading.noteName
            liveCents = reading.cents
        } else {
            liveNoteName = nil
            liveCents = nil
        }

        let locked = tracker.process(reading, at: Date())
        holdProgress = tracker.progress
        if let locked { capture(locked) }
    }

    private func capture(_ midi: Int) {
        stopListening()   // the note is locked in, so the mic goes off until the next step
        switch step {
        case .lowest: lowestMidi = midi
        case .highest: highestMidi = midi
        case .result: break
        }
    }
}

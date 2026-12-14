import AVFoundation

/// One analysis result from the microphone.
struct PitchReading: Sendable {
    let frequency: Double
    /// Continuous MIDI number (can be fractional): 69 + 12 * log2(f / 440)
    let midi: Double
    /// Nearest equal-tempered note, e.g. "A4"
    let noteName: String
    /// Offset from that nearest note in cents (-50 ... +50). Negative = flat.
    let cents: Double
    let rms: Float
}

enum PitchDetectorError: LocalizedError {
    case noInput
    var errorDescription: String? { "No microphone input is available." }
}

/// Listens to the microphone via `AVAudioEngine` and reports the sung pitch.
///
/// Readings arrive through an `AsyncStream`: `nil` means "nothing voiced" (silence / noise / unclear pitch).
final class PitchDetector {
    private let engine = AVAudioEngine()
    private var isRunning = false
    private var continuation: AsyncStream<PitchReading?>.Continuation?

    var running: Bool { isRunning }

    /// Starts the microphone. Make sure permission was granted first (see `MicPermission`).
    func start() throws -> AsyncStream<PitchReading?> {
        stop()

        try AudioSessionManager.activatePlayAndRecord()

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw PitchDetectorError.noInput }

        let (stream, continuation) = AsyncStream.makeStream(of: PitchReading?.self, bufferingPolicy: .bufferingNewest(1))
        self.continuation = continuation

        let processor = PitchProcessor(sampleRate: format.sampleRate)
        input.installTap(onBus: 0, bufferSize: 2048, format: format,
                         block: PitchDetector.makeTapBlock(processor: processor, continuation: continuation))

        engine.prepare()
        try engine.start()
        isRunning = true
        return stream
    }

    func stop() {
        if isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            isRunning = false
        }
        continuation?.finish()
        continuation = nil
    }

    /// Builds the tap callback. It runs on an audio thread, NOT the main thread.
    private static func makeTapBlock(processor: PitchProcessor,
                                     continuation: AsyncStream<PitchReading?>.Continuation) -> AVAudioNodeTapBlock {
        return { buffer, _ in
            guard let channel = buffer.floatChannelData?[0] else { return }
            let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
            switch processor.process(samples) {
            case .pending: break
            case .unvoiced: continuation.yield(nil)
            case .voiced(let reading): continuation.yield(reading)
            }
        }
    }
}

// MARK: - Pitch algorithm

/// "YIN-lite" fundamental frequency estimator:
/// 1. noise gate on RMS loudness,
/// 2. difference function + cumulative mean normalization (the core of YIN),
/// 3. first dip below an absolute threshold, then parabolic interpolation for sub-sample accuracy.
final class PitchProcessor {
    enum Result {
        case pending                    // not enough audio collected yet
        case unvoiced                   // silence or no clear pitch
        case voiced(PitchReading)
    }

    private let sampleRate: Double
    private let windowSize = 4096       // ~90 ms at 44.1/48 kHz
    private let hopSize = 2048
    private var ring: [Float] = []

    private let minFrequency = 70.0     // below E2
    private let maxFrequency = 1200.0   // above C6
    private let yinThreshold: Float = 0.15

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        ring.reserveCapacity(windowSize * 2)
    }

    func process(_ incoming: UnsafeBufferPointer<Float>) -> Result {
        ring.append(contentsOf: incoming)
        guard ring.count >= windowSize else { return .pending }

        // Analyze the most recent window, then slide forward by one hop.
        let window = Array(ring.suffix(windowSize))
        ring.removeFirst(min(hopSize, ring.count))
        if ring.count > windowSize { ring.removeFirst(ring.count - windowSize) }

        return analyze(window)
    }

    func analyze(_ x: [Float]) -> Result {
        let n = x.count

        // 1. Noise gate
        var sumSquares: Float = 0
        for sample in x { sumSquares += sample * sample }
        let rms = (sumSquares / Float(n)).squareRoot()
        guard rms >= GradingConfig.noiseGateRMS else { return .unvoiced }

        // 2. Difference function d(tau) and cumulative mean normalized difference
        let tauMin = max(2, Int(sampleRate / maxFrequency))
        let tauMax = min(Int(sampleRate / minFrequency), n / 2)
        guard tauMax > tauMin + 2 else { return .unvoiced }
        let integrationLength = n - tauMax

        var cmnd = [Float](repeating: 1, count: tauMax + 1)
        var runningSum: Float = 0
        x.withUnsafeBufferPointer { p in
            for tau in 1...tauMax {
                var sum: Float = 0
                for i in 0..<integrationLength {
                    let diff = p[i] - p[i + tau]
                    sum += diff * diff
                }
                runningSum += sum
                cmnd[tau] = runningSum > 0 ? sum * Float(tau) / runningSum : 1
            }
        }

        // 3. Absolute threshold: first dip below the threshold, walk down to its local minimum
        var tauEstimate = -1
        var tau = tauMin
        while tau < tauMax {
            if cmnd[tau] < yinThreshold {
                while tau + 1 < tauMax && cmnd[tau + 1] < cmnd[tau] { tau += 1 }
                tauEstimate = tau
                break
            }
            tau += 1
        }
        guard tauEstimate > 0 else { return .unvoiced }

        // 4. Parabolic interpolation around the minimum
        var refined = Double(tauEstimate)
        if tauEstimate > 1 && tauEstimate < tauMax {
            let s0 = cmnd[tauEstimate - 1]
            let s1 = cmnd[tauEstimate]
            let s2 = cmnd[tauEstimate + 1]
            let denominator = 2 * (2 * s1 - s2 - s0)
            if abs(denominator) > 1e-9 {
                refined += Double((s2 - s0) / denominator)
            }
        }

        let frequency = sampleRate / refined
        guard frequency >= minFrequency, frequency <= maxFrequency else { return .unvoiced }

        let midi = MusicTheory.midi(frequency: frequency)
        let nearest = Int(midi.rounded())
        return .voiced(PitchReading(frequency: frequency,
                                    midi: midi,
                                    noteName: MusicTheory.noteName(midi: nearest),
                                    cents: (midi - Double(nearest)) * 100.0,
                                    rms: rms))
    }
}

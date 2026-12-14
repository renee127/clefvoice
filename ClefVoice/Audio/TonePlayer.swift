import AVFoundation

/// Plays a pure sine-wave reference tone with an `AVAudioSourceNode`.
final class TonePlayer {
    /// State shared with the real-time audio thread. Written from the main thread, read in the render block.
    /// Reads/writes of these simple values are not locked on purpose (locking on the audio thread is a no-no);
    /// a stale value for one render cycle is harmless.
    private final class RenderState {
        var frequency: Double = 440
        var targetAmplitude: Float = 0
        var amplitude: Float = 0
        var phase: Double = 0
    }

    private let engine = AVAudioEngine()
    private let state = RenderState()
    private var sourceNode: AVAudioSourceNode?
    private var sampleRate: Double = 44100
    private var generation = 0

    private let peakAmplitude: Float = 0.25

    /// Plays `frequency` Hz for `duration` seconds, then fades out. Call from the main thread.
    /// Calling it again while a tone is sounding simply retunes the tone and restarts the timer.
    func play(frequency: Double, duration: TimeInterval = 1.0) {
        generation += 1
        let myGeneration = generation

        do {
            try AudioSessionManager.activatePlayAndRecord()
        } catch {
            // Fall back to playback-only (e.g. if the mic is unavailable).
            try? AudioSessionManager.activatePlayback()
        }

        do {
            try startEngineIfNeeded()
        } catch {
            print("TonePlayer: could not start engine: \(error)")
            return
        }

        state.frequency = frequency
        state.targetAmplitude = peakAmplitude

        // After `duration`, fade out (~10 ms time constant), then pause the engine.
        // The generation check makes sure a newer tone isn't cut off by an older timer.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, myGeneration == self.generation else { return }
            self.state.targetAmplitude = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, myGeneration == self.generation else { return }
                self.engine.pause()
            }
        }
    }

    func stop() {
        generation += 1
        state.targetAmplitude = 0
        state.amplitude = 0
        if engine.isRunning { engine.pause() }
    }

    private func startEngineIfNeeded() throws {
        if sourceNode == nil {
            let outputFormat = engine.outputNode.inputFormat(forBus: 0)
            sampleRate = outputFormat.sampleRate > 0 ? outputFormat.sampleRate : 44100
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return }

            let node = TonePlayer.makeSourceNode(state: state, sampleRate: sampleRate)
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            sourceNode = node
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    /// Builds the render block. It runs on the audio thread, so it only touches plain memory.
    private static func makeSourceNode(state: RenderState, sampleRate: Double) -> AVAudioSourceNode {
        let twoPi = 2.0 * Double.pi
        // One-pole smoothing coefficient: ~10 ms attack/release so the tone doesn't click.
        let smoothing = Float(1.0 - exp(-1.0 / (sampleRate * 0.010)))

        return AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let increment = twoPi * state.frequency / sampleRate
            var phase = state.phase
            var amplitude = state.amplitude
            let target = state.targetAmplitude

            for frame in 0..<Int(frameCount) {
                amplitude += (target - amplitude) * smoothing
                let sample = Float(sin(phase)) * amplitude
                phase += increment
                if phase >= twoPi { phase -= twoPi }
                for buffer in buffers {
                    let samples = UnsafeMutableBufferPointer<Float>(buffer)
                    samples[frame] = sample
                }
            }
            state.phase = phase
            state.amplitude = amplitude
            return noErr
        }
    }
}

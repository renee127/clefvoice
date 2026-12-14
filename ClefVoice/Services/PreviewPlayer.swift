import AVFoundation
import Observation

/// Streams the 30-second iTunes preview (.m4a) with `AVPlayer` and publishes progress for the UI.
@MainActor
@Observable
final class PreviewPlayer {
    private(set) var currentURL: URL?
    private(set) var isPlaying = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 30

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?

    var progress: Double { duration > 0 ? min(max(elapsed / duration, 0), 1) : 0 }

    func isCurrent(_ url: URL?) -> Bool {
        guard let url else { return false }
        return currentURL == url
    }

    /// Start playing `url`, or toggle pause/resume if it's already the current item.
    func toggle(_ url: URL) {
        if currentURL == url, let player {
            if isPlaying {
                player.pause()
                isPlaying = false
            } else {
                if progress >= 0.999 { player.seek(to: .zero) }
                player.play()
                isPlaying = true
            }
            return
        }
        play(url)
    }

    func play(_ url: URL) {
        stop()
        try? AudioSessionManager.activatePlayback()

        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer
        currentURL = url
        elapsed = 0
        duration = 30

        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                                                         queue: .main) { [weak self] time in
            let owner = self
            MainActor.assumeIsolated {
                owner?.handleTick(time)
            }
        }

        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                             object: item,
                                                             queue: .main) { [weak self] _ in
            let owner = self
            MainActor.assumeIsolated {
                owner?.handleEnd()
            }
        }

        newPlayer.play()
        isPlaying = true
    }

    private func handleTick(_ time: CMTime) {
        let seconds = time.seconds
        elapsed = seconds.isFinite ? seconds : 0
        if let itemSeconds = player?.currentItem?.duration.seconds, itemSeconds.isFinite, itemSeconds > 0 {
            duration = itemSeconds
        }
    }

    private func handleEnd() {
        isPlaying = false
        player?.seek(to: .zero)
        elapsed = 0
    }

    func stop() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        player = nil
        currentURL = nil
        isPlaying = false
        elapsed = 0
    }
}

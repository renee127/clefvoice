import Foundation
import Observation

enum SongLoadState: Equatable {
    case idle
    case loading
    case loaded(ITunesTrack)
    case failed(String)
}

/// Loads (and caches for this launch) the iTunes track for each interval's mnemonic song.
@MainActor
@Observable
final class LibraryViewModel {
    private(set) var states: [Int: SongLoadState] = [:]      // keyed by semitones
    var expandedSemitones: Int?
    let player = PreviewPlayer()

    @ObservationIgnored private let service = ITunesService()

    func state(for interval: IntervalInfo) -> SongLoadState {
        states[interval.semitones] ?? .idle
    }

    /// Row tapped: expand it, fetch the song if needed, and start the preview.
    func select(_ interval: IntervalInfo) async {
        if expandedSemitones == interval.semitones, case .loaded(let track) = state(for: interval) {
            // Tapping an open row again toggles its audio.
            if let url = track.previewURL { player.toggle(url) }
            return
        }
        expandedSemitones = interval.semitones

        switch state(for: interval) {
        case .loaded(let track):
            if let url = track.previewURL { player.play(url) }
        case .loading:
            return
        case .idle, .failed:
            await load(interval, autoplay: true)
        }
    }

    func retry(_ interval: IntervalInfo) async {
        await load(interval, autoplay: true)
    }

    private func load(_ interval: IntervalInfo, autoplay: Bool) async {
        states[interval.semitones] = .loading
        do {
            let track = try await service.firstTrack(for: interval.songSearchTerm)
            states[interval.semitones] = .loaded(track)
            if autoplay, expandedSemitones == interval.semitones, let url = track.previewURL {
                player.play(url)
            }
        } catch {
            states[interval.semitones] = .failed(error.localizedDescription)
        }
    }
}

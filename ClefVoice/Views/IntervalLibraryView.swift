import SwiftUI

/// Tab 2: the 12 ascending intervals, each with a famous-song mnemonic. Tap one to look up the song
/// on the iTunes Search API and play its 30-second preview.
struct IntervalLibraryView: View {
    @State private var viewModel = LibraryViewModel()

    var body: some View {
        NavigationStack {
            List(IntervalInfo.all) { interval in
                IntervalRow(interval: interval, viewModel: viewModel)
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Interval Library")
            .onDisappear { viewModel.player.stop() }
        }
    }
}

private struct IntervalRow: View {
    let interval: IntervalInfo
    let viewModel: LibraryViewModel

    private var isExpanded: Bool { viewModel.expandedSemitones == interval.semitones }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await viewModel.select(interval) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(interval.name) (\(interval.semitones) semitone\(interval.semitones == 1 ? "" : "s"))")
                            .font(.headline)
                        Text("“\(interval.songTitle)” — \(interval.songHint)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                detail
            }
        }
        .padding(.vertical, 4)
        .animation(.default, value: isExpanded)
    }

    @ViewBuilder
    private var detail: some View {
        switch viewModel.state(for: interval) {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("Finding the song on iTunes…").font(.footnote).foregroundStyle(.secondary)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
                Button("Try again") { Task { await viewModel.retry(interval) } }
                    .font(.footnote.bold())
            }
        case .loaded(let track):
            TrackCard(track: track, player: viewModel.player)
        }
    }
}

private struct TrackCard: View {
    let track: ITunesTrack
    let player: PreviewPlayer

    private var playing: Bool { player.isCurrent(track.previewURL) && player.isPlaying }
    private var isCurrent: Bool { player.isCurrent(track.previewURL) }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: track.artworkURL) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                case .failure: Image(systemName: "music.note").font(.title).foregroundStyle(.secondary)
                default: ProgressView()
                }
            }
            .frame(width: 72, height: 72)
            .background(Color.secondary.opacity(0.15))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 4) {
                Text(track.trackName ?? "Unknown track").font(.subheadline.bold()).lineLimit(2)
                Text(track.artistName ?? "Unknown artist").font(.footnote).foregroundStyle(.secondary)

                if let url = track.previewURL {
                    HStack(spacing: 10) {
                        Button {
                            player.toggle(url)
                        } label: {
                            Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill").font(.title)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(playing ? "Pause preview" : "Play preview")

                        VStack(spacing: 2) {
                            ProgressView(value: isCurrent ? player.progress : 0)
                            HStack {
                                Text(timeString(isCurrent ? player.elapsed : 0))
                                Spacer()
                                Text(timeString(isCurrent ? player.duration : 30))
                            }
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Text("No preview available for this song.").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func timeString(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

import SwiftUI
import SwiftData

/// Full-screen drill: staff, reference tone, live pitch meter, grading, and score summary overlay.
struct ActivePracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    /// Shared tab router (RootTabView). Optional so this screen still works in a preview.
    @Environment(AppRouter.self) private var router: AppRouter?
    @State private var viewModel: PracticeSessionViewModel

    /// - Parameter autoAdvance: pacing chosen on the Practice tab. false = "Wait for Next".
    init(mode: PracticeMode, clef: Clef, showSolfege: Bool, range: ClosedRange<Int>, focusSemitones: Int? = nil,
         autoAdvance: Bool = true) {
        _viewModel = State(initialValue: PracticeSessionViewModel(mode: mode, clef: clef,
                                                                  showSolfege: showSolfege,
                                                                  range: range,
                                                                  focusSemitones: focusSemitones,
                                                                  autoAdvance: autoAdvance))
    }

    var body: some View {
        ZStack {
            VStack(spacing: 14) {
                topBar
                promptHeader
                StaffView(clef: viewModel.clef, notes: viewModel.staffNotes, showSolfege: viewModel.showSolfege)
                    .padding(.horizontal)
                if let note = viewModel.transpositionNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                meterSection
                micBanner
                if viewModel.awaitingNext {
                    pacingResultLine
                        .transition(.opacity)
                } else if viewModel.waitingForSing {
                    Label("Tap Sing when you're ready.", systemImage: "mic")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .transition(.opacity)
                }
                controls
            }
            .padding(.bottom)
            .disabled(viewModel.isFinished)

            if let summary = viewModel.summary {
                Color.black.opacity(0.45).ignoresSafeArea()
                ScoreSummaryView(summary: summary,
                                 onDone: { dismiss() },
                                 onAskCoach: router == nil ? nil : { askCoach(about: summary) })
                    .padding(24)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: viewModel.isFinished)
        .animation(.easeInOut(duration: 0.2), value: viewModel.awaitingNext)
        .animation(.easeInOut(duration: 0.2), value: viewModel.waitingForSing)
        .task {
            viewModel.onFinish = { summary in
                DataService.record(summary, in: modelContext)
            }
        }
        .onDisappear { viewModel.shutdown() }
    }

    // MARK: Ask AI Coach

    /// Score Summary → "Ask AI Coach": close the drill, then switch to the AI Coach tab and send the question.
    /// The drill was already saved by `onFinish`, so closing it here loses nothing.
    /// The tab switches after the full-screen drill has finished sliding away, so UIKit never
    /// changes tabs underneath a cover that is still on screen.
    private func askCoach(about summary: SessionSummary) {
        guard let router else { return }
        let question = CoachHandoff.prompt(for: summary)
        viewModel.shutdown()
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            router.askCoach(question)
        }
    }

    // MARK: Pieces

    private var topBar: some View {
        HStack {
            Button {
                viewModel.shutdown()
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.hierarchical)
            }
            .accessibilityLabel("Close drill")
            Spacer()
            Text(viewModel.progressLabel).font(.headline)
            Spacer()
            Button {
                viewModel.playReference()
            } label: {
                Image(systemName: viewModel.isPlayingTone ? "speaker.wave.3.fill" : "speaker.wave.2.fill")
                    .font(.title2)
            }
            .accessibilityLabel("Play reference tone")
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var promptHeader: some View {
        VStack(spacing: 4) {
            Text(viewModel.currentPrompt.title).font(.title2.bold())
            if viewModel.showSolfege {
                Text(viewModel.doCaption).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var meterSection: some View {
        VStack(spacing: 10) {
            PitchMeterView(cents: viewModel.isListening ? viewModel.liveCents : nil)
            if let heard = viewModel.liveNoteName, viewModel.isListening {
                Text("Hearing \(heard)").font(.footnote).foregroundStyle(.secondary)
            }
            ProgressView(value: viewModel.holdProgress)
                .tint(.green)
                .accessibilityLabel("Hold steady")
            if viewModel.isListening {
                ProgressView(value: viewModel.timeFraction)
                    .tint(.gray)
                    .accessibilityLabel("Time left for this note")
            }
        }
        .padding(.horizontal, 24)
    }

    /// Wait for Next: tells the singer how the prompt they just finished was graded.
    /// Prompts with several sung notes (scales) get a count: "Scale done: 6 of 8 correct. …".
    private var pacingResultText: String {
        let ok = viewModel.isCurrentPromptCorrect
        let total = viewModel.currentPromptSungNoteCount
        if total > 1 {
            let noun: String
            switch viewModel.mode {
            case .scales: noun = "Scale"
            case .intervals: noun = "Interval"
            case .singleNotes: noun = "Notes"
            }
            return "\(noun) done: \(viewModel.currentPromptHitCount) of \(total) correct. Tap Next when you're ready."
        }
        return ok ? "Correct! Tap Next when you're ready." : "Missed. Try again, or tap Next."
    }

    private var pacingResultLine: some View {
        let ok = viewModel.isCurrentPromptCorrect
        return Label(pacingResultText,
                     systemImage: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.subheadline.bold())
            .foregroundStyle(ok ? Color.green : Color.red)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
    }

    @ViewBuilder
    private var micBanner: some View {
        if viewModel.micStatus == .denied {
            VStack(spacing: 6) {
                Text("Microphone access is off. Turn it on in Settings to get live pitch feedback.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.footnote.bold())
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 24)
        }
        if let message = viewModel.errorMessage {
            Text(message).font(.footnote).foregroundStyle(.red).padding(.horizontal, 24)
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Button {
                    viewModel.playReference()
                } label: {
                    Label("Play Reference", systemImage: "speaker.wave.2")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    viewModel.playTarget()
                } label: {
                    Label("Hint", systemImage: "lightbulb")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    viewModel.skip()
                } label: {
                    Label("Skip", systemImage: "forward.end")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(viewModel.awaitingNext)
            }
            .padding(.horizontal)

            if viewModel.awaitingNext {
                // Wait for Next: takes the place of the Sing / Stop button, so the controls stay the same
                // height and the "now we've got it" badge (lift 90) stays clear of them.
                HStack(spacing: 14) {
                    Button {
                        viewModel.tryAgain()
                    } label: {
                        Label("Try again", systemImage: "arrow.counterclockwise")
                            .font(.headline)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityHint("Redo this note, interval, or scale from the start. Only your latest try counts.")

                    Button {
                        viewModel.next()
                    } label: {
                        Label(viewModel.isAtLastPrompt ? "Finish" : "Next",
                              systemImage: viewModel.isAtLastPrompt ? "flag.checkered" : "arrow.right")
                            .font(.title3.bold())
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                .frame(maxWidth: 360)
                .padding(.horizontal)
                .transition(.opacity)
            } else {
                Button {
                    Task { await viewModel.toggleListening() }
                } label: {
                    Label(viewModel.isListening ? "Stop" : "Sing", systemImage: viewModel.isListening ? "stop.fill" : "mic.fill")
                        .font(.title3.bold())
                        .padding(.vertical, 6)
                        .frame(maxWidth: 240)
                }
                .buttonStyle(.borderedProminent)
                .tint(viewModel.isListening ? .red : .blue)
                .controlSize(.large)
            }

            #if targetEnvironment(simulator)
            Button("Simulator demo: mark this note correct") { viewModel.simulateHit() }
                .font(.footnote)
                .disabled(viewModel.awaitingNext)
            #endif
        }
    }
}

import SwiftUI
import SwiftData
import UIKit

/// Widest the calibration column gets. iPhone portrait is narrower than this, so phones stay
/// full-bleed. iPad (portrait and landscape) and wide sheets keep the pitch readout and buttons
/// in a centered column instead of stretching them across the window.
private enum CalibrationLayout {
    static let columnMaxWidth: CGFloat = 520
}

/// "Find my range" (opened from Profile > Vocal range preset).
/// Step 1: hold your lowest comfortable note. Step 2: hold your highest. Then review and save.
struct RangeCalibrationView: View {
    let profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: RangeCalibrationViewModel

    init(profile: UserProfile) {
        self.profile = profile
        _viewModel = State(initialValue: RangeCalibrationViewModel())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    switch viewModel.step {
                    case .lowest, .highest:
                        captureContent
                    case .result:
                        resultContent
                    }
                }
                .padding()
                // Room for the name badge at the bottom of the sheet.
                .padding(.bottom, 56)
                // Cap to a readable column. The scroll view proposes its current width, so this
                // recenters in portrait and landscape. iPhone portrait is already under the cap.
                .frame(maxWidth: CalibrationLayout.columnMaxWidth)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle("Find my range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel() }
                }
            }
        }
        // Start listening as soon as the sheet opens.
        .task { await viewModel.startListening() }
        // Swiping the sheet down, Cancel and Save all end up here: the mic must never stay on.
        .onDisappear { viewModel.shutdown() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                viewModel.refreshMicStatus()   // e.g. back from Settings
            } else {
                viewModel.pauseListening()
            }
        }
        .nameOverlay(lift: 16)
    }

    // MARK: Steps 1 and 2

    @ViewBuilder
    private var captureContent: some View {
        let isLowest = viewModel.step == .lowest
        VStack(spacing: 8) {
            Text(isLowest ? "STEP 1 OF 2 · LOWEST NOTE" : "STEP 2 OF 2 · HIGHEST NOTE")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Text(isLowest
                 ? "Slide down to the lowest note you can sing comfortably."
                 : "Now slide up to the highest note you can sing comfortably.")
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            Text("Hold it steady for about a second and the app will lock it in. No straining.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }

        micBanner

        if let captured = viewModel.capturedMidi {
            capturedCard(midi: captured, isLowest: isLowest)
        } else {
            liveCard
        }
    }

    private var statusLine: String {
        switch viewModel.micStatus {
        case .denied:
            return "The microphone is off."
        case .unknown:
            return "Waiting for microphone access…"
        case .granted:
            if !viewModel.isListening { return "Paused. Tap Start listening." }
            if viewModel.liveNoteName == nil { return "Sing a note…" }
            return viewModel.holdProgress > 0 ? "Hold it steady…" : "Listening…"
        }
    }

    private var liveCard: some View {
        VStack(spacing: 14) {
            Text(viewModel.liveNoteName ?? "–")
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(viewModel.liveNoteName == nil ? Color.secondary : Color.primary)
                .minimumScaleFactor(0.5)
                .frame(height: 84)

            VStack(spacing: 6) {
                HStack {
                    Text("FLAT").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                    Text("SHARP").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                CalibrationMeter(cents: viewModel.liveCents)
            }

            ProgressView(value: viewModel.holdProgress)

            Text(statusLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if viewModel.micStatus == .granted && !viewModel.isListening {
                Button {
                    Task { await viewModel.startListening() }
                } label: {
                    Label("Start listening", systemImage: "mic.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func capturedCard(midi: Int, isLowest: Bool) -> some View {
        VStack(spacing: 14) {
            Label("Locked in", systemImage: "checkmark.seal.fill")
                .font(.headline)
                .foregroundStyle(.green)
            Text(MusicTheory.noteName(midi: midi))
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
            Text(isLowest ? "Your lowest note" : "Your highest note")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Button {
                    Task { await viewModel.redoStep() }
                } label: {
                    Label("Redo", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await viewModel.continueToNext() }
                } label: {
                    Text(isLowest ? "Next: highest note" : "See my range")
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var micBanner: some View {
        if viewModel.micStatus == .denied {
            VStack(spacing: 6) {
                Text("Microphone access is off. Turn it on in Settings so ClefVoice can hear your range.")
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
        }
        if let message = viewModel.errorMessage {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: Result

    @ViewBuilder
    private var resultContent: some View {
        if let result = viewModel.result {
            VStack(spacing: 14) {
                Text("YOUR RANGE")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                if let problem = result.problem {
                    Text("Lowest \(MusicTheory.noteName(midi: result.low)) · Highest \(MusicTheory.noteName(midi: result.high))")
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Text(problem)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                } else {
                    Text(result.label)
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.center)
                    Text("\(result.semitones) semitones")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Label("Closest voice type: \(result.suggestedVoice.rawValue) (\(result.suggestedVoice.rangeLabel))",
                          systemImage: "person.wave.2")
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                    Text("Saving sets your drills to your own notes. You can switch back to a preset any time in Profile.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if result.semitones < 12 {
                        Text("That's under an octave, so a few drills may reach just outside your range.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .padding()
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))

            VStack(spacing: 12) {
                Button {
                    save(result)
                } label: {
                    Label("Save my range", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!result.isUsable)

                Button {
                    Task { await viewModel.redoAll() }
                } label: {
                    Label("Redo", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button("Cancel", role: .cancel) { cancel() }
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
    }

    // MARK: Actions

    private func save(_ result: CalibratedRange) {
        guard result.isUsable else { return }
        profile.applyCalibratedRange(low: result.low, high: result.high, voice: result.suggestedVoice)
        try? modelContext.save()
        viewModel.shutdown()
        dismiss()
    }

    private func cancel() {
        viewModel.shutdown()
        dismiss()
    }
}

/// Small flat/sharp marker for the note being sung. The centre line is "right on the note".
private struct CalibrationMeter: View {
    /// Offset from the nearest note, -50 ... +50 (nil = nothing being sung).
    let cents: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Rectangle().fill(Color.secondary.opacity(0.6))
                    .frame(width: 2)
                    .offset(x: width / 2 - 1)
                if let cents {
                    let clamped = max(-50, min(50, cents))
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 22, height: 22)
                        .offset(x: width / 2 + CGFloat(clamped / 50) * (width / 2) - 11)
                        .animation(.easeOut(duration: 0.12), value: clamped)
                }
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

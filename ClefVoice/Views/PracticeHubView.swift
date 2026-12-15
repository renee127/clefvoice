import SwiftUI
import SwiftData

/// UserDefaults key for the pacing choice on the Practice tab (true = Auto-advance, false = Wait for Next).
enum PracticeSettings {
    static let autoAdvanceKey = "clefvoice.practice.autoAdvance"
}

/// Tab 1: streak, clef + solfège toggles, the three practice modes, and the pacing choice.
struct PracticeHubView: View {
    @Query private var profiles: [UserProfile]

    var body: some View {
        NavigationStack {
            if let profile = profiles.first {
                PracticeHubContent(profile: profile)
            } else {
                ProgressView("Setting up…")
            }
        }
    }
}

private struct PracticeLaunch: Identifiable {
    let id = UUID()
    let mode: PracticeMode
    let autoAdvance: Bool
    /// Interval drills only: one interval to practice (from the AI Coach's "Start drill"). nil = mixed.
    var focusSemitones: Int? = nil
}

private struct PracticeHubContent: View {
    @Bindable var profile: UserProfile
    @State private var launch: PracticeLaunch?
    /// Pacing for every practice mode. Saved in UserDefaults, so it stays set next time the app opens.
    /// Stored here rather than in the SwiftData UserProfile, so no data migration is needed.
    @AppStorage(PracticeSettings.autoAdvanceKey) private var autoAdvance = true
    /// Shared tab router (RootTabView). The AI Coach's "Start drill" button leaves a drill here.
    @Environment(AppRouter.self) private var router: AppRouter?

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                settingsCard
                VStack(alignment: .leading, spacing: 12) {
                    Text("PRACTICE MODES").font(.caption.bold()).foregroundStyle(.secondary)
                    ForEach(PracticeMode.allCases) { mode in
                        Button { launch = PracticeLaunch(mode: mode, autoAdvance: autoAdvance) } label: { modeRow(mode) }
                            .buttonStyle(.plain)
                    }
                }
                pacingSection
            }
            .padding()
            // Extra room at the bottom so the "now we've got it" badge (lift 12, added in RootTabView)
            // doesn't cover the PACING card when scrolled all the way down.
            .padding(.bottom, 44)
        }
        .navigationTitle("ClefVoice")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { streakBadge }
        }
        // AI Coach → "Start drill": open the suggested drill (on first appear, or if this tab is already loaded).
        .onAppear { startPendingDrill() }
        .onChange(of: router?.pendingDrill) { _, _ in startPendingDrill() }
        .fullScreenCover(item: $launch) { launch in
            ActivePracticeView(mode: launch.mode,
                               clef: profile.clef,
                               showSolfege: profile.showSolfege,
                               range: profile.midiRange,
                               focusSemitones: launch.focusSemitones,
                               autoAdvance: launch.autoAdvance)
                // Full-screen covers sit above the tab bar, so they need the badge too.
                // Lifted higher to clear the practice and summary buttons.
                .nameOverlay(lift: 90)
        }
    }

    /// Opens the drill the AI Coach suggested, once. Uses the singer's current pacing choice.
    private func startPendingDrill() {
        guard launch == nil, let router, let request = router.takePendingDrill() else { return }
        if let clef = request.clef {
            profile.clef = clef
        }
        launch = PracticeLaunch(mode: request.mode,
                                autoAdvance: autoAdvance,
                                focusSemitones: request.mode == .intervals ? request.focusSemitones : nil)
    }

    /// PACING: Auto-advance (default) or Wait for Next, with a one-line explanation that follows the choice.
    private var pacingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PACING").font(.caption.bold()).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Picker("Pacing", selection: $autoAdvance) {
                    Text("Auto-advance").tag(true)
                    Text("Wait for Next").tag(false)
                }
                .pickerStyle(.segmented)

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: autoAdvance ? "forward.fill" : "hand.tap.fill")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 22)
                    Text(autoAdvance
                         ? "After each note is graded, the next one comes automatically."
                         : "After each note, interval, or scale, the app waits. Tap Next to continue, or Try again to redo it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .animation(.easeInOut(duration: 0.2), value: autoAdvance)
            }
            .padding()
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var streakBadge: some View {
        let streak = DataService.displayedStreak(profile)
        return Label("\(streak) day streak", systemImage: "flame.fill")
            .font(.subheadline.bold())
            .foregroundStyle(streak > 0 ? Color.orange : Color.secondary)
            .accessibilityLabel("\(streak) day practice streak")
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Clef").font(.subheadline.bold())
            Picker("Clef", selection: Binding(get: { profile.clef }, set: { profile.clef = $0 })) {
                ForEach(Clef.allCases) { clef in Text(clef.rawValue).tag(clef) }
            }
            .pickerStyle(.segmented)

            Toggle("Solfège labels (Do-Re-Mi)", isOn: $profile.showSolfege)

            Divider()
            HStack {
                Image(systemName: "person.wave.2")
                Text(profile.isCustomRange
                     ? "Custom range: \(profile.rangeLabel)"
                     : "\(profile.voice.rawValue) range: \(profile.rangeLabel)")
                    .font(.footnote)
                Spacer()
                Text("Change in Profile").font(.caption).foregroundStyle(.secondary)
            }
            .foregroundStyle(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func modeRow(_ mode: PracticeMode) -> some View {
        HStack(spacing: 14) {
            Image(systemName: mode.icon)
                .font(.title2)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(mode.rawValue).font(.headline)
                Text(mode.blurb).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }
}

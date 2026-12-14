import SwiftUI
import SwiftData
import Charts
import Combine

/// Tab 4: streak, overall accuracy, SATB range preset, clef preference, and accuracy-per-interval chart.
struct ProfileView: View {
    @Query private var profiles: [UserProfile]
    @Query private var stats: [IntervalStat]
    @Query private var sessions: [PracticeSession]

    var body: some View {
        NavigationStack {
            if let profile = profiles.first {
                ProfileForm(profile: profile, stats: stats, sessions: sessions)
            } else {
                ProgressView("Setting up…")
            }
        }
    }
}

private struct ProfileForm: View {
    @Bindable var profile: UserProfile
    let stats: [IntervalStat]
    let sessions: [PracticeSession]
    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var sync: SyncService
    @State private var showLogoutConfirm = false

    private struct Bar: Identifiable {
        let name: String
        let order: Int
        let accuracy: Double      // 0...100
        let attempts: Int
        var id: String { name }
    }

    private var bars: [Bar] {
        IntervalInfo.all.map { info in
            let stat = stats.first { $0.intervalName == info.name }
            let attempts = stat?.attempts ?? 0
            let accuracy = attempts == 0 ? 0 : Double(stat?.hits ?? 0) / Double(attempts) * 100
            return Bar(name: info.shortName, order: info.semitones, accuracy: accuracy, attempts: attempts)
        }
    }

    private var overallAccuracy: String {
        let total = sessions.reduce(0) { $0 + $1.totalQuestions }
        guard total > 0 else { return "—" }
        let correct = sessions.reduce(0) { $0 + $1.correctCount }
        return "\(Int((Double(correct) / Double(total) * 100).rounded()))%"
    }

    var body: some View {
        Form {
            accountSection

            Section {
                HStack(spacing: 0) {
                    statBlock(value: "\(DataService.displayedStreak(profile))", label: "Day streak", symbol: "flame.fill", tint: .orange)
                    Divider()
                    statBlock(value: overallAccuracy, label: "Accuracy", symbol: "target", tint: .green)
                    Divider()
                    statBlock(value: "\(sessions.count)", label: "Drills", symbol: "checkmark.circle.fill", tint: .blue)
                }
                .frame(height: 80)
            }

            Section("Vocal range preset") {
                Picker("Voice type", selection: Binding(get: { profile.voice }, set: { profile.voice = $0 })) {
                    ForEach(VoiceType.allCases) { voice in Text(voice.rawValue).tag(voice) }
                }
                .pickerStyle(.segmented)
                Text("Range: \(profile.voice.rangeLabel). Drills are transposed to stay inside this range.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Clef") {
                Picker("Preferred clef", selection: Binding(get: { profile.clef }, set: { profile.clef = $0 })) {
                    ForEach(Clef.allCases) { clef in Text(clef.rawValue).tag(clef) }
                }
                .pickerStyle(.segmented)
            }

            Section("Accuracy by interval") {
                if bars.allSatisfy({ $0.attempts == 0 }) {
                    Text("Finish an Intervals drill to see your accuracy here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Chart(bars) { bar in
                    BarMark(x: .value("Accuracy", bar.accuracy),
                            y: .value("Interval", bar.name))
                        .foregroundStyle(bar.accuracy >= 70 ? Color.green : Color.orange)
                        .annotation(position: .trailing) {
                            if bar.attempts > 0 {
                                Text("\(Int(bar.accuracy.rounded()))%")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                }
                .chartXScale(domain: 0...100)
                .chartYScale(domain: IntervalInfo.all.map(\.shortName))
                .frame(height: 360)
            }

            Section("AI Coach provider") {
                Picker("Provider", selection: Binding(get: { profile.aiProvider },
                                                      set: { profile.aiProvider = $0 })) {
                    ForEach(LLMProvider.allCases) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .pickerStyle(.segmented)
                Text("Select your preferred AI provider for your coach.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Profile")
        .confirmationDialog("Log out of ClefVoice?", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
            Button("Log out", role: .destructive) { auth.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your progress is saved in the cloud and returns when you log back in. This device's copy is cleared, so check that Cloud sync says \"Up to date\" first.")
        }
    }

    /// Signed-in email, sync status, and Log out. In guest mode: a button to sign up or log in.
    @ViewBuilder
    private var accountSection: some View {
        Section("Account") {
            if auth.isSignedIn {
                LabeledContent("Signed in as", value: auth.email ?? "your account")
                LabeledContent("Cloud sync") {
                    Text(sync.statusText)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                }
                Button("Sync now") { sync.syncNow() }
                Button("Log out", role: .destructive) { showLogoutConfirm = true }
            } else {
                Text("You're using ClefVoice without an account, so your progress stays on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Sign up or log in to sync") { auth.leaveGuestMode() }
            }
        }
    }

    private func statBlock(value: String, label: String, symbol: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(value).font(.title2.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

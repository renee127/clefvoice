import SwiftUI
import SwiftData
import Combine

/// The 4-tab bar: Practice, Library, AI Coach, Profile.
/// Each tab gets the "now we've got it" badge just above the tab bar,
/// at a slightly different height to stay clear of that screen's content.
///
/// `AppRouter` (App/AppRouter.swift) holds the selected tab, so the Score Summary's
/// "Ask AI Coach" button can jump to the AI Coach tab, and the coach's "Start drill"
/// button can jump back to Practice.
struct RootTabView: View {
    @EnvironmentObject private var sync: SyncService
    @Query private var profiles: [UserProfile]

    /// One router for the whole signed-in session.
    @State private var router = AppRouter()

    var body: some View {
        TabView(selection: $router.selectedTab) {
            PracticeHubView()
                .nameOverlay(lift: 12)
                .tabItem { Label("Practice", systemImage: "music.mic") }
                .tag(AppTab.practice)

            IntervalLibraryView()
                .nameOverlay(lift: 16)
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(AppTab.library)

            // lift 68: the badge floats just above the chat input bar (the input bar is about 52 pt tall).
            AICoachView()
                .nameOverlay(lift: 68)
                .tabItem { Label("AI Coach", systemImage: "sparkles") }
                .tag(AppTab.coach)

            ProfileView()
                .nameOverlay(lift: 16)
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
                .tag(AppTab.profile)
        }
        // Every tab (and the drill screen they present) can read the router.
        .environment(router)
        // Profile edits (voice type, clef, solfège) are stamped and uploaded by SyncService.
        .onChange(of: profiles.first?.fingerprint) { _, _ in
            sync.profileChanged()
        }
        // A finished drill can change the streak. DataService posts this after saving it.
        .onReceive(NotificationCenter.default.publisher(for: .practiceSessionRecorded)) { _ in
            sync.profileChanged()
        }
    }
}

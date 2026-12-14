import SwiftUI
import SwiftData
import FirebaseCore

@main
@MainActor
struct ClefVoiceApp: App {
    /// SwiftData container for the three models. Created once at launch.
    let container: ModelContainer
    /// Firebase email/password accounts (plus guest mode).
    let auth: AuthService
    /// Keeps SwiftData and Firestore in step while signed in.
    let sync: SyncService

    init() {
        // Reads GoogleService-Info.plist. It must be in the app target (see FIREBASE_SETUP.md).
        FirebaseApp.configure()

        let container: ModelContainer
        do {
            container = try ModelContainer(for: UserProfile.self, PracticeSession.self, IntervalStat.self)
        } catch {
            fatalError("Could not create the SwiftData container: \(error)")
        }
        // First launch: create the default profile (Alto, Treble, solfège on) and one stat row per interval.
        DataService.seedIfNeeded(in: ModelContext(container))

        let auth = AuthService()
        let sync = SyncService(container: container)
        // Wire sign-in / sign-out to the sync service, then start listening.
        auth.onUserChange = { uid in
            sync.userChanged(uid: uid)
        }
        auth.start()

        self.container = container
        self.auth = auth
        self.sync = sync
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environmentObject(auth)
                .environmentObject(sync)
        }
        .modelContainer(container)
    }
}

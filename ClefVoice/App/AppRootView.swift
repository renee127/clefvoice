import SwiftUI

/// The app's launch flow:
/// - Signed in with Firebase, or in an active guest session → straight to the four tabs.
///   Both are remembered between launches, so a user who didn't log out skips the splash.
/// - Otherwise (fresh install, or after logging out / leaving guest mode) →
///   animated SplashView → "Get Started" → Login / Sign Up (AuthView).
struct AppRootView: View {
    @EnvironmentObject private var auth: AuthService

    /// Firebase restores the signed-in user and the guest flag is read from UserDefaults,
    /// both inside `AuthService.init()`, before the first frame. So this is correct at launch
    /// and a returning user never sees a flash of the splash.
    private var hasSession: Bool { auth.isSignedIn || auth.isGuest }

    var body: some View {
        LaunchFlowView(hasSession: hasSession)
            // When a session ends (log out / leave guest mode) or starts, SwiftUI rebuilds the flow
            // with fresh state, so `passedSplash` goes back to false and the splash shows again.
            // Doing it this way (instead of onChange) means no one-frame flash of the Login screen.
            .id(hasSession)
    }
}

/// Chooses between the tabs, the splash and Login / Sign Up for one "session state".
private struct LaunchFlowView: View {
    let hasSession: Bool

    @EnvironmentObject private var sync: SyncService
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// True after the user taps "Get Started" on the splash.
    @State private var passedSplash = false

    private enum Screen: Equatable {
        case tabs, splash, auth
    }

    private var screen: Screen {
        if hasSession { return .tabs }
        return passedSplash ? .auth : .splash
    }

    var body: some View {
        ZStack {
            switch screen {
            case .tabs:
                RootTabView()
                    .transition(.opacity)

            case .splash:
                SplashView {
                    withAnimation(transitionAnimation) { passedSplash = true }
                }
                // The badge sits under the Get Started button (button has 84 pt of space below it).
                .nameOverlay(lift: 16)
                .transition(splashTransition)

            case .auth:
                AuthView()
                    .nameOverlay(lift: 12)
                    .transition(authTransition)
            }
        }
        .animation(transitionAnimation, value: screen)
        .onChange(of: scenePhase) { _, phase in
            // Back in the foreground: if the last sync didn't finish (offline), try again.
            if phase == .active { sync.retryIfNeeded() }
        }
    }

    // MARK: Transitions

    private var transitionAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.3) : .easeInOut(duration: 0.5)
    }

    /// Splash fades out and gently zooms forward.
    private var splashTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 1.06))
    }

    /// Login / Sign Up fades in while sliding up slightly.
    private var authTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)),
                          removal: .opacity)
    }
}

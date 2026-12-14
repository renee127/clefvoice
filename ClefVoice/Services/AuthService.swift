import Foundation
import FirebaseAuth
import Combine

/// Firebase email/password accounts, plus an optional "Continue without account" (guest) mode.
///
/// - The app root shows the Login / Sign Up screen when `isSignedIn` and `isGuest` are both false.
/// - Firebase keeps you signed in between launches, so `currentUser` is already set when the app opens.
/// - `onUserChange` is how SyncService hears about sign-in and sign-out.
@MainActor
final class AuthService: ObservableObject {

    // MARK: State the UI reads

    @Published private(set) var userID: String?
    @Published private(set) var email: String?
    /// True while a sign-up / log-in / reset request is running (disables the buttons).
    @Published private(set) var isBusy = false
    /// Red text under the form.
    @Published var errorMessage: String?
    /// Green text under the form (e.g. "Reset email sent").
    @Published var infoMessage: String?
    /// "Continue without account": the app works fully, but progress stays on this device.
    @Published private(set) var isGuest: Bool

    var isSignedIn: Bool { userID != nil }

    /// Called with the new uid (nil = signed out) every time the Firebase auth state changes,
    /// including once right after `start()` with the current state.
    var onUserChange: (@MainActor (String?) -> Void)?

    private var listener: AuthStateDidChangeListenerHandle?
    private static let guestKey = "clefvoice.guestMode"

    init() {
        let user = Auth.auth().currentUser
        userID = user?.uid
        email = user?.email
        isGuest = UserDefaults.standard.bool(forKey: AuthService.guestKey)
    }

    // MARK: Listening for sign-in / sign-out

    /// Call once at launch, after `FirebaseApp.configure()` and after `onUserChange` is set.
    func start() {
        guard listener == nil else { return }
        // @Sendable keeps this closure off the main actor, because Firebase calls it from its own code.
        // It only copies plain values out and then hops to the main actor.
        listener = Auth.auth().addStateDidChangeListener { @Sendable [weak self] _, user in
            let uid = user?.uid
            let mail = user?.email
            guard let owner = self else { return }
            Task { @MainActor in
                owner.apply(uid: uid, email: mail)
            }
        }
    }

    private func apply(uid: String?, email: String?) {
        userID = uid
        self.email = email
        if uid != nil {
            // Once you have an account, a later log-out should return to the login screen, not to guest mode.
            setGuest(false)
            errorMessage = nil
            infoMessage = nil
        }
        onUserChange?(uid)
    }

    // MARK: Guest mode

    func continueAsGuest() {
        errorMessage = nil
        infoMessage = nil
        setGuest(true)
    }

    /// From the Profile tab: leave guest mode so the Login / Sign Up screen appears.
    func leaveGuestMode() {
        errorMessage = nil
        infoMessage = nil
        setGuest(false)
    }

    private func setGuest(_ value: Bool) {
        isGuest = value
        UserDefaults.standard.set(value, forKey: AuthService.guestKey)
    }

    // MARK: Actions

    /// Creates the account. On success Firebase signs you in and the listener switches the app to the tabs.
    @discardableResult
    func signUp(email: String, password: String) async -> Bool {
        errorMessage = nil
        infoMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await Auth.auth().createUser(withEmail: email.trimmingCharacters(in: .whitespacesAndNewlines),
                                                 password: password)
            return true
        } catch {
            errorMessage = AuthService.friendlyMessage(for: error)
            return false
        }
    }

    @discardableResult
    func signIn(email: String, password: String) async -> Bool {
        errorMessage = nil
        infoMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            _ = try await Auth.auth().signIn(withEmail: email.trimmingCharacters(in: .whitespacesAndNewlines),
                                             password: password)
            return true
        } catch {
            errorMessage = AuthService.friendlyMessage(for: error)
            return false
        }
    }

    @discardableResult
    func sendPasswordReset(email: String) async -> Bool {
        errorMessage = nil
        infoMessage = nil
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@") else {
            errorMessage = "Enter your email address first, then tap Forgot password."
            return false
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await Auth.auth().sendPasswordReset(withEmail: trimmed)
            infoMessage = "If an account exists for \(trimmed), a reset link is on its way. Check your inbox and spam folder."
            return true
        } catch {
            errorMessage = AuthService.friendlyMessage(for: error)
            return false
        }
    }

    func signOut() {
        errorMessage = nil
        infoMessage = nil
        do {
            try Auth.auth().signOut()
            // The listener fires next: userID becomes nil, SyncService clears this device's copy.
        } catch {
            errorMessage = AuthService.friendlyMessage(for: error)
        }
    }

    func clearMessages() {
        errorMessage = nil
        infoMessage = nil
    }

    // MARK: Friendly errors

    /// Turns Firebase's technical errors into short sentences. We match on the numeric code
    /// (the same numbers listed in Firebase's AuthErrors.swift) so this compiles on any SDK version.
    static func friendlyMessage(for error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            return "No internet connection. Check your network and try again."
        }
        guard ns.domain == "FIRAuthErrorDomain" else {
            return "Something went wrong. Please try again."
        }
        switch ns.code {
        case 17007: return "An account with that email already exists. Try logging in instead."
        case 17008: return "That email address doesn't look right. Check it and try again."
        case 17026: return "Choose a stronger password: at least 6 characters."
        case 17009, 17011, 17004: return "Incorrect email or password. Try again, or tap Forgot password."
        case 17010: return "Too many attempts. Wait a few minutes and try again."
        case 17020: return "No internet connection. Check your network and try again."
        case 17005: return "This account has been disabled."
        case 17034: return "Enter your email address."
        case 17014: return "For security, please log out and log back in, then try again."
        case 17006: return "Email/password sign-in isn't turned on yet. In the Firebase console, open Authentication, then Sign-in method, and enable Email/Password."
        default: return "Something went wrong (code \(ns.code)). Please try again."
        }
    }
}

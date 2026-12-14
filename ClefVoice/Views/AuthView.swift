import SwiftUI

/// Login / Sign Up screen. Shown before the tabs when you are signed out and not in guest mode.
struct AuthView: View {
    @EnvironmentObject private var auth: AuthService

    private enum Mode: String, CaseIterable, Identifiable {
        case login = "Log In"
        case signUp = "Sign Up"
        var id: String { rawValue }
    }

    private enum Field { case email, password, confirm }

    @State private var mode: Mode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var showReset = false
    @State private var resetEmail = ""
    @FocusState private var focus: Field?

    private var passwordsMatch: Bool { mode == .login || password == confirmPassword }

    private var canSubmit: Bool {
        email.contains("@") && password.count >= 6 && passwordsMatch && !auth.isBusy
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                header

                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                .pickerStyle(.segmented)

                VStack(spacing: 12) {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focus, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focus = .password }
                        .fieldStyle()

                    SecureField("Password (6+ characters)", text: $password)
                        .textContentType(mode == .signUp ? .newPassword : .password)
                        .focused($focus, equals: .password)
                        .submitLabel(mode == .signUp ? .next : .go)
                        .onSubmit {
                            if mode == .signUp { focus = .confirm } else { submit() }
                        }
                        .fieldStyle()

                    if mode == .signUp {
                        SecureField("Confirm password", text: $confirmPassword)
                            .textContentType(.newPassword)
                            .focused($focus, equals: .confirm)
                            .submitLabel(.go)
                            .onSubmit { submit() }
                            .fieldStyle()
                        if !confirmPassword.isEmpty && !passwordsMatch {
                            Text("Passwords don't match.")
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                if let message = auth.errorMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let info = auth.infoMessage {
                    Text(info)
                        .font(.footnote)
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(action: submit) {
                    HStack {
                        if auth.isBusy { ProgressView().tint(.white) }
                        Text(mode == .login ? "Log In" : "Create Account")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)

                if mode == .login {
                    Button("Forgot password?") {
                        resetEmail = email
                        showReset = true
                    }
                    .font(.subheadline)
                    .disabled(auth.isBusy)
                }

                Divider().padding(.vertical, 4)

                VStack(spacing: 6) {
                    Button("Continue without an account") {
                        auth.continueAsGuest()
                    }
                    .font(.subheadline.weight(.semibold))
                    Text("Everything works, but your progress stays on this device. You can sign up later from the Profile tab.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(24)
            .padding(.bottom, 56)   // keeps the last button clear of the bottom badge
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: mode) { _, _ in
            auth.clearMessages()
            confirmPassword = ""
        }
        .alert("Reset your password", isPresented: $showReset) {
            TextField("Email", text: $resetEmail)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
            Button("Send link") {
                Task { await auth.sendPasswordReset(email: resetEmail) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("We'll email you a link to choose a new password.")
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.mic")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text("ClefVoice")
                .font(.largeTitle.bold())
            Text(mode == .login ? "Welcome back. Log in to sync your progress."
                                : "Create an account to save your progress in the cloud.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 24)
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        let mail = email
        let pass = password
        let currentMode = mode
        Task {
            if currentMode == .login {
                await auth.signIn(email: mail, password: pass)
            } else {
                await auth.signUp(email: mail, password: pass)
            }
        }
    }
}

private extension View {
    /// Rounded text-field look shared by the three fields.
    func fieldStyle() -> some View {
        self
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }
}

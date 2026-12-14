import SwiftUI
import SwiftData
import Combine

/// Tab 3: the AI Vocal Coach chat (issue #9).
/// A segmented picker at the top switches between FAU LLM, ChatGPT, and Gemini (#11).
/// Tool calling (#10): activity pills ("Checking your stats…") show while the coach uses a tool and
/// stay above its reply; a suggested drill shows as a card with a "Start drill" button.
/// The Score Summary's "Ask AI Coach" button sends its question here through `AppRouter`.
struct AICoachView: View {
    @StateObject private var viewModel = AICoachViewModel()
    @Query private var profiles: [UserProfile]
    @Environment(\.modelContext) private var modelContext
    /// Shared tab router (RootTabView). Optional so previews without it still work.
    @Environment(AppRouter.self) private var router: AppRouter?

    @State private var showSettings = false
    @State private var showClearConfirm = false
    /// Scroll target at the very bottom of the chat.
    private let bottomID = "coach-bottom"

    private var singer: CoachSingerContext {
        CoachSingerContext(profile: profiles.first)
    }

    /// The provider saved in the profile (shared with the Profile tab and synced to Firestore).
    private var profileProvider: LLMProvider {
        profiles.first?.aiProvider ?? .faullm
    }

    private var providerSelection: Binding<LLMProvider> {
        Binding(get: { profileProvider },
                set: { newValue in
                    if let profile = profiles.first { profile.aiProvider = newValue }
                    viewModel.setProvider(newValue)
                })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProviderPickerBar(selection: providerSelection)
                if !viewModel.hasAPIKey {
                    CoachSetupBanner(provider: viewModel.provider) {
                        showSettings = true
                    }
                }
                if let error = viewModel.errorMessage {
                    CoachErrorBanner(message: error,
                                     canRetry: viewModel.canRetry,
                                     onRetry: { viewModel.retry() },
                                     onDismiss: { viewModel.errorMessage = nil })
                }
                chatScroll
            }
            // The input bar sits above the tab bar and moves up with the keyboard.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                CoachInputBar(viewModel: viewModel)
            }
            .navigationTitle("AI Vocal Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Label("Coach settings", systemImage: "slider.horizontal.3")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showClearConfirm = true
                    } label: {
                        Label("Clear chat", systemImage: "trash")
                    }
                    .disabled(viewModel.messages.isEmpty && !viewModel.isThinking)
                }
            }
            .confirmationDialog("Clear this chat?", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("Clear chat", role: .destructive) { viewModel.clearChat() }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showSettings) {
                CoachSettingsSheet(viewModel: viewModel)
            }
        }
        .onAppear {
            viewModel.attach(modelContext: modelContext)
            viewModel.updateSinger(singer)
            viewModel.setProvider(profileProvider)
            // First visit to this tab may come from "Ask AI Coach".
            takeHandoff()
        }
        .onChange(of: router?.pendingCoachPrompt) { _, _ in
            // "Ask AI Coach" while this tab was already loaded.
            takeHandoff()
        }
        .onChange(of: profileProvider) { _, newValue in
            // Keeps the chat in step when the provider is changed on the Profile tab.
            viewModel.setProvider(newValue)
        }
        .onChange(of: singer) { _, newValue in
            viewModel.updateSinger(newValue)
        }
    }

    /// Sends the Score Summary's question once (the router clears it when it is taken).
    private func takeHandoff() {
        guard let request = router?.takePendingCoachPrompt() else { return }
        viewModel.receiveHandoff(request.text)
    }

    /// "Start drill" on a drill card: switch to Practice and open that drill. nil hides the button.
    private var startDrillAction: ((CoachDrillSuggestion) -> Void)? {
        guard let router else { return nil }
        return { suggestion in router.startDrill(suggestion.drillRequest) }
    }

    // MARK: Messages

    private var chatScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if viewModel.messages.isEmpty {
                        CoachWelcomeView(singer: singer,
                                         suggestions: viewModel.suggestions,
                                         canAsk: viewModel.hasAPIKey) { suggestion in
                            viewModel.send(suggestion)
                        }
                    }
                    ForEach(viewModel.messages) { message in
                        VStack(alignment: .leading, spacing: 6) {
                            if !message.activities.isEmpty {
                                CoachActivityPills(activities: message.activities)
                            }
                            CoachBubble(message: message)
                            if let drill = message.drill {
                                CoachDrillCard(drill: drill, onStart: startDrillAction)
                            }
                        }
                        .id(message.id)
                    }
                    if viewModel.isThinking {
                        if !viewModel.liveActivities.isEmpty {
                            CoachActivityPills(activities: viewModel.liveActivities)
                        }
                        CoachThinkingRow()
                    }
                    // Extra space so the newest bubble isn't hidden behind the "now we've got it" badge.
                    Color.clear
                        .frame(height: 44)
                        .id(bottomID)
                }
                .padding(.horizontal)
                .padding(.top, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: viewModel.messages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: viewModel.isThinking) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: viewModel.liveActivities) { _, _ in
                scrollToBottom(proxy)
            }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.25)) {
            proxy.scrollTo(bottomID, anchor: .bottom)
        }
    }
}

// MARK: - Bubbles

/// Renders Markdown (bold, italics, inline code, links) while keeping the line breaks.
enum CoachMarkdown {
    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

private struct CoachBubble: View {
    let message: CoachChatMessage

    private var isUser: Bool { message.speaker == .user }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 48) }
            if !isUser {
                Image(systemName: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(.tint)
                    .padding(.bottom, 8)
                    .accessibilityHidden(true)
            }
            Text(CoachMarkdown.attributed(message.text))
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .foregroundStyle(isUser ? Color.white : Color.primary)
                .background(isUser ? Color.accentColor : Color(.secondarySystemBackground),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if !isUser { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isUser ? "You: \(message.text)" : "Coach: \(message.text)")
    }
}

private struct CoachThinkingRow: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Coach is thinking…")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.leading, 24)
        .accessibilityLabel("Coach is thinking")
    }
}

// MARK: - Tool activity pills and drill card (#10)

/// Small capsules such as "Checking your stats…" (spinner) → "Checked your stats" (icon).
private struct CoachActivityPills: View {
    let activities: [CoachToolActivity]

    var body: some View {
        // Wraps onto more lines only if there are many tools; usually one row.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { pills }
            VStack(alignment: .leading, spacing: 6) { pills }
        }
        .padding(.leading, 24)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(activities.map(\.label).joined(separator: ", "))
    }

    @ViewBuilder
    private var pills: some View {
        ForEach(activities) { activity in
            HStack(spacing: 5) {
                if activity.state == .running {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: activity.symbolName)
                        .font(.caption2)
                }
                Text(activity.label)
                    .font(.caption)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(activity.state == .failed ? Color.orange : Color.secondary)
            .background(Color(.tertiarySystemFill), in: Capsule())
        }
    }
}

/// The drill from recommend_drill, with a button that opens it on the Practice tab.
private struct CoachDrillCard: View {
    let drill: CoachDrillSuggestion
    /// nil hides the button.
    let onStart: ((CoachDrillSuggestion) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: drill.mode.icon)
                    .font(.headline)
                    .frame(width: 32, height: 32)
                    .background(Color.accentColor.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(drill.title).font(.subheadline.bold())
                    Text("\(drill.mode.rawValue) · \(drill.clef.rawValue) clef")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if !drill.targetIntervals.isEmpty {
                Text("Targets: " + drill.targetIntervals.joined(separator: ", "))
                    .font(.caption)
            }
            Text(drill.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let onStart {
                Button {
                    onStart(drill)
                } label: {
                    Label("Start drill", systemImage: "play.fill")
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.leading, 24)
        .padding(.trailing, 48)
    }
}

// MARK: - Empty state with starter suggestions

private struct CoachWelcomeView: View {
    let singer: CoachSingerContext
    let suggestions: [String]
    let canAsk: Bool
    let onSuggestion: (String) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("Hi! I'm your AI Vocal Coach.")
                .font(.title3.bold())
            Text("Ask me about sight-singing, intervals, or vocal technique. I know you're a \(singer.voiceType) who reads \(singer.clef) clef.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button {
                        onSuggestion(suggestion)
                    } label: {
                        HStack {
                            Image(systemName: "music.note")
                            Text(suggestion)
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.accentColor.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAsk)
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .padding(.horizontal, 8)
    }
}

// MARK: - Banners

private struct CoachErrorBanner: View {
    let message: String
    let canRetry: Bool
    let onRetry: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            if canRetry {
                Button("Try again", action: onRetry)
                    .font(.footnote.bold())
                    .buttonStyle(.borderless)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.bold())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss error")
        }
        .padding(12)
        .background(Color.orange.opacity(0.12))
    }
}

/// Shown when the active provider has no API key. Offers a button to the settings sheet,
/// where a key can be pasted into the Keychain (see TRUSSED_SETUP.md for the other ways).
private struct CoachSetupBanner: View {
    let provider: LLMProvider
    let onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(provider.displayName) key not found", systemImage: "key.fill")
                .font(.subheadline.bold())
            Text("Add \(provider.primaryKeyName) to Secrets.xcconfig, or tap Coach settings to paste a \(provider.displayName) key. You can also pick another provider above.")
                .font(.footnote)
            HStack {
                Button("Coach settings", action: onOpenSettings)
                    .font(.footnote.bold())
                    .buttonStyle(.bordered)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.yellow.opacity(0.18))
    }
}

// MARK: - Provider picker

/// Segmented FAU LLM / ChatGPT / Gemini picker at the top of the chat.
private struct ProviderPickerBar: View {
    @Binding var selection: LLMProvider

    var body: some View {
        Picker("AI provider", selection: $selection) {
            ForEach(LLMProvider.allCases) { provider in
                Text(provider.displayName).tag(provider)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityLabel("AI provider")
    }
}

// MARK: - Input bar

private struct CoachInputBar: View {
    @ObservedObject var viewModel: AICoachViewModel

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask your coach…", text: $viewModel.draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .submitLabel(.send)
                .onSubmit {
                    if viewModel.canSend { viewModel.sendDraft() }
                }

            Button {
                viewModel.sendDraft()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .symbolRenderingMode(.hierarchical)
            }
            .disabled(!viewModel.canSend)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.bar)
    }
}

// MARK: - Settings sheet (per-provider model + key)

/// Per-provider settings (#11): for each provider, its model name, a secure field to paste or
/// replace its API key (saved in the Keychain), a Delete key button, and where its key was found.
private struct CoachSettingsSheet: View {
    @ObservedObject var viewModel: AICoachViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(LLMProvider.allCases) { provider in
                        HStack {
                            Label(provider.displayName, systemImage: provider.symbolName)
                            if provider == viewModel.provider {
                                Text("Active")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                            }
                            Spacer()
                            if viewModel.keySource(for: provider) != nil {
                                Label("Key set", systemImage: "checkmark.circle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.green)
                            } else {
                                Label("No key", systemImage: "xmark.circle")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Providers")
                } footer: {
                    Text("Switch providers with the picker at the top of the chat or on the Profile tab. Your conversation stays when you switch.")
                }

                ForEach(LLMProvider.allCases) { provider in
                    ProviderSettingsSection(viewModel: viewModel, provider: provider)
                }

                Section {
                    Text("Keys saved here go into the iOS Keychain. On an unsigned simulator the Keychain may be unavailable; the app then keeps the key in a simulator-only fallback, which is less secure.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Coach Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ProviderSettingsSection: View {
    @ObservedObject var viewModel: AICoachViewModel
    let provider: LLMProvider

    @State private var keyDraft = ""
    @State private var keyStatus: String?
    @State private var showDeleteConfirm = false

    private var modelBinding: Binding<String> {
        Binding(get: { viewModel.model(for: provider) },
                set: { viewModel.setModel($0, for: provider) })
    }

    var body: some View {
        Section {
            // Model
            TextField(provider.defaultModel, text: modelBinding)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Reset model to default (\(provider.defaultModel))") {
                viewModel.resetModel(for: provider)
            }
            .disabled(viewModel.model(for: provider) == provider.defaultModel)

            // Key source (never the key itself)
            if let source = viewModel.keySource(for: provider) {
                LabeledContent("Key found in", value: source.rawValue)
            } else {
                LabeledContent("Key found in", value: "Nowhere yet")
            }

            // Paste / replace key
            SecureField(viewModel.hasInAppKey(for: provider) ? "Paste a new key to replace it" : "Paste API key",
                        text: $keyDraft)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .textContentType(.password)
            Button(viewModel.hasInAppKey(for: provider) ? "Replace saved key" : "Save key to Keychain") {
                if viewModel.saveKey(keyDraft, for: provider) {
                    keyDraft = ""
                    keyStatus = "Saved."
                } else {
                    keyStatus = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "Paste a key first."
                        : "Couldn't save the key. Try again."
                }
            }
            if let keyStatus {
                Text(keyStatus)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if viewModel.hasInAppKey(for: provider) {
                Button("Delete saved key", role: .destructive) {
                    showDeleteConfirm = true
                }
            }
        } header: {
            Label(provider.displayName, systemImage: provider.symbolName)
        } footer: {
            Text("Model name for \(provider.displayName) (default \(provider.defaultModel)). Key lookup order: Keychain (saved here), then Xcode scheme environment variable, then Info.plist / Secrets.xcconfig.")
        }
        .confirmationDialog("Delete the saved \(provider.displayName) key?",
                            isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("Delete key", role: .destructive) {
                viewModel.deleteKey(for: provider)
                keyStatus = "Saved key deleted."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only the key saved in the app is deleted. A key from the Xcode scheme or Secrets.xcconfig is still used if there is one.")
        }
    }
}

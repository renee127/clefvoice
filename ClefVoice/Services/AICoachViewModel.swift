import Foundation
import Combine
import SwiftData

// MARK: - What the screen shows

/// One chat bubble on the AI Coach screen.
struct CoachChatMessage: Identifiable, Equatable {
    enum Speaker: Equatable {
        case user
        case coach
    }

    let id = UUID()
    let speaker: Speaker
    let text: String
    /// #10: tools the coach used for this reply, shown as small pills above the bubble.
    var activities: [CoachToolActivity] = []
    /// #10: a drill from recommend_drill, shown as a card with "Start drill" under the bubble.
    var drill: CoachDrillSuggestion? = nil
}

/// The singer's settings that go into the coach's system prompt (read from UserProfile).
struct CoachSingerContext: Equatable {
    var voiceType: String
    var rangeLabel: String
    var clef: String

    static let `default` = CoachSingerContext(voiceType: VoiceType.alto.rawValue,
                                              rangeLabel: VoiceType.alto.rangeLabel,
                                              clef: Clef.treble.rawValue)

    init(voiceType: String, rangeLabel: String, clef: String) {
        self.voiceType = voiceType
        self.rangeLabel = rangeLabel
        self.clef = clef
    }

    init(profile: UserProfile?) {
        guard let profile else {
            self = .default
            return
        }
        voiceType = profile.voice.rawValue
        rangeLabel = profile.voice.rangeLabel
        clef = profile.clef.rawValue
    }
}

// MARK: - System prompt

enum CoachPrompt {
    static func systemPrompt(for singer: CoachSingerContext) -> String {
        """
        You are the ClefVoice AI Vocal Coach, a friendly, encouraging sight-singing and ear-training coach \
        inside the ClefVoice iOS app.

        About this singer:
        - Voice type: \(singer.voiceType) (comfortable range about \(singer.rangeLabel))
        - Preferred clef: \(singer.clef)

        How to coach:
        - Help with sight-singing, reading notes on the \(singer.clef) clef, solfège (movable do), intervals, \
        scales, ear training, pitch accuracy, breathing, posture, and healthy vocal technique.
        - Suggest examples that suit a \(singer.voiceType) range.
        - Well-known songs are great for remembering intervals (for example "Twinkle, Twinkle, Little Star" \
        opens with a perfect 5th, and "Here Comes the Bride" opens with a perfect 4th). Only name the opening \
        interval of a song if you are confident it is correct.
        - Keep answers short and practical: a few sentences or a short list. Use Markdown (bold, bullet lists) \
        when it helps.
        - Be warm and judgment-free, like a patient choir director.

        Tools (when available):
        - get_vocal_stats: the singer's saved range preset, clef, streak, per-interval accuracy, and recent \
        sessions. Call it before giving personal advice such as "what should I practice?" or "how am I doing?".
        - search_song_mnemonic: a song that opens with an interval, from the ClefVoice library. Prefer it over \
        guessing song examples.
        - recommend_drill: a ClefVoice drill aimed at the singer's weakest spots. The app shows it as a card \
        with a Start drill button, so mention the drill briefly instead of repeating every detail.
        Never invent stats; if a tool returns no data, say so and give general advice.

        Stay on music topics. If the user asks about something unrelated to music, singing, or the ClefVoice app, \
        politely say you can only help with music and invite a music question.
        """
    }
}

// MARK: - View model

/// State and logic for the AI Coach chat (#9), provider switching (#11), and tool calling (#10).
///
/// The conversation sent to the AI service is `history`: user and assistant turns in order, kept across turns
/// so the coach remembers the conversation. The system prompt is built fresh for every request and put
/// in front, so a changed voice type or clef is picked up right away.
///
/// Tool calling (#10): each request sends the three tools in `CoachTools.definitions`. When the reply asks
/// for tools, they run on the device (`CoachToolbox`), the assistant's tool_calls message and one
/// `role: "tool"` result per call are added, and the request is sent again, up to `CoachTools.maxRounds`
/// rounds. Those tool turns are only used inside that one question; `history` keeps just the user's
/// question and the final answer, so switching providers mid-chat never sends another provider's tool ids.
/// If a provider rejects tools (a 4xx error about tools/functions), the question is asked again without
/// tools, and that provider is sent plain chat for the rest of the app session.
@MainActor
final class AICoachViewModel: ObservableObject {

    // MARK: State the UI reads

    /// Bubbles shown on screen (user and coach only).
    @Published private(set) var messages: [CoachChatMessage] = []
    /// True while waiting for the AI service ("Coach is thinking…").
    @Published private(set) var isThinking = false
    /// #10: pills for the tools running for the reply that's on its way ("Checking your stats…").
    /// When the reply arrives they move onto that coach message.
    @Published private(set) var liveActivities: [CoachToolActivity] = []
    /// Red banner text, or nil.
    @Published var errorMessage: String?
    /// The text in the input field.
    @Published var draft = ""
    /// The provider chosen in the segmented picker (mirrors `UserProfile.selectedAIProvider`).
    @Published private(set) var provider: LLMProvider = .faullm
    /// Model names per provider. Each one is saved in UserDefaults when it changes.
    @Published private var models: [LLMProvider: String] = [:]
    /// Bumped after saving or deleting an in-app key, so the screen re-checks which keys exist.
    @Published private(set) var keyRevision = 0

    /// Model name for the active provider (two-way binding for the settings sheet).
    var modelName: String {
        get { model(for: provider) }
        set { setModel(newValue, for: provider) }
    }

    func model(for provider: LLMProvider) -> String {
        models[provider] ?? ProviderModelStore.model(for: provider, in: defaults)
    }

    func setModel(_ name: String, for provider: LLMProvider) {
        models[provider] = name
        ProviderModelStore.saveModel(name, for: provider, in: defaults)
    }

    /// The model actually sent: the saved name, or the provider's default if the field is blank.
    func effectiveModel(for provider: LLMProvider) -> String {
        let trimmed = model(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.defaultModel : trimmed
    }

    /// False when the active provider has no API key; the screen then shows setup instructions.
    var hasAPIKey: Bool { apiKeySource != nil }
    /// Which place the active provider's key came from. Never shows the key itself.
    var apiKeySource: APIKeySource? {
        _ = keyRevision
        return APIKeyResolver.resolve(for: provider, defaults: defaults)?.source
    }

    func keySource(for provider: LLMProvider) -> APIKeySource? {
        _ = keyRevision
        return APIKeyResolver.resolve(for: provider, defaults: defaults)?.source
    }

    /// True when this provider has a key saved in the app (Keychain or simulator fallback),
    /// which is the only kind the app can delete.
    func hasInAppKey(for provider: LLMProvider) -> Bool {
        _ = keyRevision
        return KeychainStore.read(for: provider, defaults: defaults) != nil
    }

    var canSend: Bool {
        hasAPIKey && !isThinking && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Starter suggestions shown before the first message.
    let suggestions = [
        "How do I hear a perfect 5th?",
        "What's the difference between a major and minor 3rd?",
        "Tips for staying on pitch while sight-singing?",
        "What should I practice today?"
    ]

    // MARK: Private

    /// The messages array sent to the AI service (without the system prompt).
    private(set) var history: [ChatCompletionMessage] = []
    private var singer: CoachSingerContext = .default
    private var sendTask: Task<Void, Never>?
    /// Bumped on every send and on clear, so a reply that arrives after "Clear chat" is ignored.
    private var generation = 0

    private let client: TrussedClient
    private let defaults: UserDefaults
    /// SwiftData context for the tools (set by AICoachView). nil = tools report "no data".
    private var modelContext: ModelContext?
    /// Providers that rejected the `tools` field this app session; they get plain chat.
    private var toolsUnsupported: Set<LLMProvider> = []

    init(client: TrussedClient = TrussedClient(), defaults: UserDefaults = .standard) {
        self.client = client
        self.defaults = defaults
        for p in LLMProvider.allCases {
            models[p] = ProviderModelStore.model(for: p, in: defaults)
        }
    }

    // MARK: Provider

    /// Called by AICoachView when `UserProfile.selectedAIProvider` changes (either picker).
    /// Switching providers keeps the conversation.
    func setProvider(_ newProvider: LLMProvider) {
        guard newProvider != provider else { return }
        provider = newProvider
        // Clear an error about a missing key; the new provider may have one.
        if errorMessage?.contains(" key not found") == true {
            errorMessage = nil
        }
    }

    // MARK: In-app keys (Keychain)

    @discardableResult
    func saveKey(_ key: String, for provider: LLMProvider) -> Bool {
        let ok = KeychainStore.save(key, for: provider, defaults: defaults)
        keyRevision += 1
        if ok, errorMessage?.contains(" key not found") == true { errorMessage = nil }
        return ok
    }

    func deleteKey(for provider: LLMProvider) {
        KeychainStore.delete(for: provider, defaults: defaults)
        keyRevision += 1
    }

    // MARK: Data for the tools

    /// Called by AICoachView with its `@Environment(\.modelContext)`.
    func attach(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: Hand-off from the Score Summary

    /// "Ask AI Coach" on the Score Summary. Sends the question right away when possible;
    /// otherwise (no key yet, or a reply still coming) puts it in the input field to send later.
    func receiveHandoff(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if hasAPIKey && !isThinking {
            send(trimmed)
        } else {
            draft = trimmed
            if !hasAPIKey {
                errorMessage = TrussedError.missingKey(provider: provider).errorDescription
            }
        }
    }

    // MARK: Singer context

    func updateSinger(_ context: CoachSingerContext) {
        singer = context
    }

    // MARK: Sending

    /// Sends whatever is in the input field.
    func sendDraft() {
        guard canSend else { return }
        let text = draft
        draft = ""
        send(text)
    }

    /// Sends a message (from the input field or a suggestion chip).
    func send(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return }
        guard hasAPIKey else {
            errorMessage = TrussedError.missingKey(provider: provider).errorDescription
            return
        }
        errorMessage = nil
        messages.append(CoachChatMessage(speaker: .user, text: text))
        history.append(.user(text))
        startRequest()
    }

    /// After an error: ask again with the same conversation (the failed user turn is still in `history`).
    func retry() {
        guard !isThinking, hasAPIKey, history.last?.role == "user" else { return }
        errorMessage = nil
        startRequest()
    }

    var canRetry: Bool {
        errorMessage != nil && !isThinking && hasAPIKey && history.last?.role == "user"
    }

    private func startRequest() {
        isThinking = true
        liveActivities = []
        generation += 1
        let myGeneration = generation
        let requestMessages = [ChatCompletionMessage.system(CoachPrompt.systemPrompt(for: singer))] + history
        // Capture the provider and its model now, so switching providers mid-request
        // doesn't change which key or model this request uses.
        let requestProvider = provider
        let model = effectiveModel(for: requestProvider)

        sendTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.runToolLoop(messages: requestMessages,
                                                        model: model,
                                                        provider: requestProvider,
                                                        generation: myGeneration)
                guard self.generation == myGeneration else { return }
                self.history.append(.assistant(result.text))
                self.messages.append(CoachChatMessage(speaker: .coach,
                                                      text: result.text,
                                                      activities: result.activities,
                                                      drill: result.drill))
                self.liveActivities = []
                self.isThinking = false
            } catch is CancellationError {
                guard self.generation == myGeneration else { return }
                self.liveActivities = []
                self.isThinking = false
            } catch {
                guard self.generation == myGeneration else { return }
                self.liveActivities = []
                self.isThinking = false
                self.errorMessage = (error as? TrussedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    // MARK: Tool loop (#10)

    private struct LoopResult {
        var text: String
        var activities: [CoachToolActivity]
        var drill: CoachDrillSuggestion?
    }

    /// Asks the model, runs any tools it requests, and asks again until it answers in text.
    private func runToolLoop(messages startMessages: [ChatCompletionMessage],
                             model: String,
                             provider requestProvider: LLMProvider,
                             generation myGeneration: Int) async throws -> LoopResult {
        let client = self.client
        var working = startMessages
        var useTools = !toolsUnsupported.contains(requestProvider)
        var retriedWithoutTools = false
        var rounds = 0
        var activities: [CoachToolActivity] = []
        var drill: CoachDrillSuggestion?

        while true {
            try Task.checkCancellation()
            // After the last allowed round, keep the tools listed but ask for a text answer ("none").
            let lastRound = rounds >= CoachTools.maxRounds
            let reply: TrussedReply
            do {
                reply = try await client.complete(messages: working,
                                                  model: model,
                                                  provider: requestProvider,
                                                  tools: useTools ? CoachTools.definitions : nil,
                                                  toolChoice: useTools ? (lastRound ? "none" : "auto") : nil)
            } catch let error as TrussedError where useTools && !retriedWithoutTools && error.looksLikeToolsUnsupported {
                // Fallback: this provider/model doesn't take tools. Ask the same question as plain chat,
                // without any tool turns from earlier rounds.
                toolsUnsupported.insert(requestProvider)
                useTools = false
                retriedWithoutTools = true
                working = startMessages
                activities = []
                drill = nil
                if generation == myGeneration { liveActivities = [] }
                continue
            }

            let calls = useTools ? CoachToolCall.parse(reply.message.toolCalls) : []
            if calls.isEmpty || lastRound {
                guard !reply.content.isEmpty else { throw TrussedError.emptyReply }
                return LoopResult(text: reply.content, activities: activities, drill: drill)
            }

            rounds += 1
            // Echo the assistant's tool request back unchanged (ids, and any provider extras inside them).
            working.append(ChatCompletionMessage(role: "assistant",
                                                 content: reply.message.content,
                                                 toolCalls: CoachToolCall.echoed(reply.message.toolCalls)))

            let toolbox = CoachToolbox(context: modelContext)
            for call in calls {
                try Task.checkCancellation()
                let activity = CoachToolActivity(toolName: call.name)
                activities.append(activity)
                if generation == myGeneration { liveActivities = activities }

                let output = await toolbox.run(call)
                if let index = activities.firstIndex(where: { $0.id == activity.id }) {
                    activities[index].state = output.succeeded ? .done : .failed
                }
                if let suggestion = output.drill { drill = suggestion }
                if generation == myGeneration { liveActivities = activities }

                working.append(ChatCompletionMessage(role: "tool",
                                                     content: output.json,
                                                     toolCallID: call.id,
                                                     name: call.name))
            }
        }
    }

    // MARK: Clearing

    /// Clears the chat and cancels a reply that is still on its way.
    func clearChat() {
        // Bump first, so a reply that lands while the task is being cancelled is ignored.
        generation += 1
        sendTask?.cancel()
        sendTask = nil
        messages.removeAll()
        history.removeAll()
        liveActivities = []
        isThinking = false
        errorMessage = nil
    }

    /// Puts one provider's model name back to its default.
    func resetModel(for provider: LLMProvider) {
        setModel(provider.defaultModel, for: provider)
    }
}

import Foundation

// MARK: - Settings (endpoint lives in Swift; only the API keys come from config)

/// Where the Trussed AI gateway lives.
enum TrussedConfig {
    /// OpenAI-compatible chat-completions endpoint of FAU CoECS Trussed AI.
    /// All three providers (FAU LLM, ChatGPT, Gemini) go through this same endpoint.
    /// Kept in Swift on purpose: `//` starts a comment in an .xcconfig file, so URLs don't belong there.
    static let endpoint = URL(string: "https://trussed.eng.fau.edu/provider/generic/chat/completions")!
    static let portalURL = URL(string: "https://trussedportal.hpc.fau.edu/")!

    /// Kept from #9 so older code still compiles; the real per-provider defaults are in `LLMProvider`.
    static var defaultModel: String { LLMProvider.faullm.defaultModel }
}

// MARK: - Providers (#11)

/// The three LLM providers, all reached through the Trussed gateway.
/// `rawValue` is the text stored in `UserProfile.selectedAIProvider` (which syncs to Firestore),
/// so it must stay "FAU LLM", "ChatGPT", or "Gemini".
enum LLMProvider: String, CaseIterable, Identifiable, Codable, Sendable {
    case faullm = "FAU LLM"
    case chatgpt = "ChatGPT"
    case gemini = "Gemini"

    var id: String { rawValue }

    /// Name shown in the pickers.
    var displayName: String { rawValue }

    /// Model used when the user hasn't typed a different one.
    var defaultModel: String {
        switch self {
        case .faullm: return "gemma4-vibe"
        case .chatgpt: return "gpt-5.6-luna"
        case .gemini: return "gemini-3.8-flash"
        }
    }

    /// Names of the scheme environment variable / Info.plist (xcconfig) entry for this provider's key.
    var configKeyNames: [String] {
        switch self {
        case .faullm: return ["FAULLM_API_KEY"]
        case .chatgpt: return ["CHATGPT_API_KEY"]
        case .gemini: return ["GEMINI_API_KEY"]
        }
    }

    /// The key name shown to the user in missing-key messages (matches Secrets.xcconfig).
    var primaryKeyName: String { configKeyNames[0] }

    var symbolName: String {
        switch self {
        case .faullm: return "building.columns"
        case .chatgpt: return "bubble.left.and.bubble.right"
        case .gemini: return "sparkles"
        }
    }

    /// Reads a stored `selectedAIProvider` string. Unknown or old values fall back to FAU LLM,
    /// so existing installs and cloud copies never break.
    static func from(storedValue: String?) -> LLMProvider {
        guard let storedValue else { return .faullm }
        let trimmed = storedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = LLMProvider(rawValue: trimmed) { return exact }
        switch trimmed.lowercased().replacingOccurrences(of: " ", with: "") {
        case "faullm", "fau": return .faullm
        case "chatgpt", "openai", "gpt": return .chatgpt
        case "gemini", "google": return .gemini
        default: return .faullm
        }
    }
}

// MARK: - Per-provider model names (UserDefaults)

enum ProviderModelStore {
    /// #9 saved one model name under this key. It becomes the FAU LLM model if no per-provider value exists.
    static let legacyModelKey = "clefvoice.trussed.model"

    static func defaultsKey(for provider: LLMProvider) -> String {
        "clefvoice.llm.model." + provider.rawValue.replacingOccurrences(of: " ", with: "")
    }

    static func model(for provider: LLMProvider, in defaults: UserDefaults = .standard) -> String {
        if let saved = cleaned(defaults.string(forKey: defaultsKey(for: provider))) {
            return saved
        }
        if provider == .faullm, let legacy = cleaned(defaults.string(forKey: legacyModelKey)) {
            return legacy
        }
        return provider.defaultModel
    }

    /// Saves a model name for one provider. Empty (or the default) goes back to the provider's default.
    static func saveModel(_ name: String, for provider: LLMProvider, in defaults: UserDefaults = .standard) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == provider.defaultModel {
            defaults.removeObject(forKey: defaultsKey(for: provider))
            if provider == .faullm { defaults.removeObject(forKey: legacyModelKey) }
        } else {
            defaults.set(trimmed, forKey: defaultsKey(for: provider))
        }
    }

    private static func cleaned(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

// MARK: - JSON value (for the optional `tools` field, used by #10)

/// A small JSON tree so tool definitions can be written as plain Swift dictionaries later.
indirect enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

// MARK: - Request types

/// One entry in the `messages` array: `{ "role": ..., "content": ... }`.
/// The optional fields are for tool calling (#10) and are left nil (and not sent) for plain chat.
struct ChatCompletionMessage: Codable, Equatable, Sendable {
    /// "system", "user", "assistant", or (for #10) "tool".
    var role: String
    /// Some models return `content: null` when they ask for a tool call, so this is optional.
    var content: String?
    /// #10: the assistant's tool requests, kept as raw JSON so they can be echoed back unchanged
    /// (Gemini hides long "thought signatures" inside the ids).
    var toolCalls: [JSONValue]?
    /// #10: links a "tool" result message to the tool call it answers.
    var toolCallID: String?
    /// #10: the tool's name on a "tool" result message.
    var name: String?

    enum CodingKeys: String, CodingKey {
        case role, content, name
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
    }

    init(role: String, content: String?, toolCalls: [JSONValue]? = nil,
         toolCallID: String? = nil, name: String? = nil) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.name = name
    }

    /// Decodes `content` whether it is a string, null, or (some providers) an array of
    /// `{ "type": "text", "text": "..." }` parts, which are joined into one string.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decodeIfPresent(String.self, forKey: .role) ?? "assistant"
        toolCalls = try container.decodeIfPresent([JSONValue].self, forKey: .toolCalls)
        toolCallID = try container.decodeIfPresent(String.self, forKey: .toolCallID)
        name = try container.decodeIfPresent(String.self, forKey: .name)

        if let text = try? container.decodeIfPresent(String.self, forKey: .content) {
            content = text
        } else if let parts = try? container.decodeIfPresent([ContentPart].self, forKey: .content) {
            let joined = parts.compactMap(\.text).joined()
            content = joined.isEmpty ? nil : joined
        } else {
            content = nil
        }
    }

    private struct ContentPart: Decodable {
        var text: String?
    }

    static func system(_ text: String) -> ChatCompletionMessage { ChatCompletionMessage(role: "system", content: text) }
    static func user(_ text: String) -> ChatCompletionMessage { ChatCompletionMessage(role: "user", content: text) }
    static func assistant(_ text: String) -> ChatCompletionMessage { ChatCompletionMessage(role: "assistant", content: text) }
}

/// The JSON body of the POST request.
struct ChatCompletionRequest: Encodable, Sendable {
    var model: String
    var messages: [ChatCompletionMessage]
    /// #10: tool schemas. nil for plain chat; nil values are left out of the JSON.
    var tools: [JSONValue]?
    var toolChoice: String?

    enum CodingKeys: String, CodingKey {
        case model, messages, tools
        case toolChoice = "tool_choice"
    }
}

// MARK: - Response types

/// The JSON body of a successful reply. Only the fields we use are listed; extra fields are ignored.
struct ChatCompletionResponse: Decodable, Sendable {
    struct Choice: Decodable, Sendable {
        var message: ChatCompletionMessage?
        var finishReason: String?

        enum CodingKeys: String, CodingKey {
            case message
            case finishReason = "finish_reason"
        }
    }

    var choices: [Choice]?
}

/// What one call returned.
struct TrussedReply: Sendable {
    /// The assistant's text (may be empty if the model only asked for a tool call).
    var content: String
    /// The assistant message as received, so #10 can append it (with its tool_calls) to the history.
    var message: ChatCompletionMessage
    var finishReason: String?
}

// MARK: - Errors

enum TrussedError: LocalizedError, Equatable {
    case missingKey(provider: LLMProvider)
    case network(String)
    case unauthorized(status: Int)       // 401 / 403
    case notFound(status: Int)           // 404 (often a wrong model name or endpoint)
    case rateLimited
    case server(status: Int, detail: String?)
    case emptyReply
    case badResponse

    var errorDescription: String? {
        switch self {
        case .missingKey(let provider):
            return "\(provider.displayName) key not found — add \(provider.primaryKeyName) to Secrets.xcconfig, or paste it in Coach settings (slider icon)."
        case .network(let detail):
            return "Couldn't reach the AI service. Check your internet connection and try again. (\(detail))"
        case .unauthorized(let status):
            return "The AI provider didn't accept the request (HTTP \(status)). Check the selected provider's API key and model name."
        case .notFound(let status):
            return "The AI provider couldn't find that model (HTTP \(status)). Check the model name in Coach settings (slider icon)."
        case .rateLimited:
            return "Too many requests right now. Wait a moment and try again."
        case .server(let status, let detail):
            if let detail, !detail.isEmpty {
                return "The AI provider returned an error (HTTP \(status)): \(detail)"
            }
            return "The AI provider returned an error (HTTP \(status)). Please try again."
        case .emptyReply:
            return "The coach sent back an empty reply. Try asking again."
        case .badResponse:
            return "The coach's reply couldn't be read. Please try again."
        }
    }
}

extension TrussedError {
    /// #10: true when the provider rejected the request because of the `tools` / `tool_choice` fields
    /// (some models or gateways don't support function calling). The coach then asks again without tools.
    /// Only 4xx errors whose message mentions tools or functions count, so a bad key or model name
    /// still shows its normal error.
    var looksLikeToolsUnsupported: Bool {
        guard case .server(let status, let detail) = self, (400..<500).contains(status) else { return false }
        let text = (detail ?? "").lowercased()
        // An empty 400/422 body right after sending tools is most likely the tools too.
        if text.isEmpty { return status == 400 || status == 422 }
        return text.contains("tool") || text.contains("function")
    }
}

// MARK: - Client

/// Sends chat-completions requests to the Trussed AI gateway with async/await and URLSession.
/// It does not store the conversation: the caller (AICoachViewModel) keeps the messages array
/// across turns and passes it in, which keeps this client easy to reuse for #10's tool loop.
struct TrussedClient: Sendable {
    var endpoint: URL = TrussedConfig.endpoint
    var session: URLSession = .shared
    /// Supplies the API key for a provider (Keychain, then scheme env var, then Info.plist/xcconfig).
    /// Swappable so tests can inject keys without touching the Keychain.
    var apiKeyProvider: @Sendable (LLMProvider) -> String? = { APIKeyResolver.resolve(for: $0)?.key }

    /// Sends `messages` (system prompt + full history) and returns the assistant's reply.
    /// - Parameters:
    ///   - tools: #10 tool (function) definitions. nil or empty = plain chat, no `tools` field is sent.
    ///   - toolChoice: "auto" (default when tools are sent) or "none" (tools stay visible to the model,
    ///     but it must answer in text; used for the last round of the tool loop).
    func complete(messages: [ChatCompletionMessage],
                  model: String,
                  provider: LLMProvider = .faullm,
                  tools: [JSONValue]? = nil,
                  toolChoice: String? = nil) async throws -> TrussedReply {
        guard let apiKey = apiKeyProvider(provider) else { throw TrussedError.missingKey(provider: provider) }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body = ChatCompletionRequest(model: model,
                                         messages: messages,
                                         tools: tools,
                                         toolChoice: (tools?.isEmpty == false) ? (toolChoice ?? "auto") : nil)
        request.httpBody = try JSONEncoder().encode(body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TrussedError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else { throw TrussedError.badResponse }
        switch http.statusCode {
        case 200..<300:
            break
        case 401, 403:
            throw TrussedError.unauthorized(status: http.statusCode)
        case 404:
            throw TrussedError.notFound(status: http.statusCode)
        case 429:
            throw TrussedError.rateLimited
        default:
            throw TrussedError.server(status: http.statusCode, detail: TrussedClient.errorDetail(from: data))
        }

        let decoded: ChatCompletionResponse
        do {
            decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        } catch {
            throw TrussedError.badResponse
        }
        guard let choice = decoded.choices?.first, let message = choice.message else {
            throw TrussedError.emptyReply
        }
        let text = (message.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // #10: a tool-call turn legitimately has no text, so only fail when there are no tool calls either.
        if text.isEmpty && (message.toolCalls?.isEmpty ?? true) {
            throw TrussedError.emptyReply
        }
        return TrussedReply(content: text, message: message, finishReason: choice.finishReason)
    }

    /// Pulls a short human-readable message out of an error body such as `{"error": {"message": "..."}}`.
    /// Never includes request headers, so the API key can't leak into an error message.
    static func errorDetail(from data: Data) -> String? {
        struct Envelope: Decodable {
            struct Inner: Decodable { var message: String? }
            var error: Inner?
            var message: String?
        }
        var text: String?
        if let envelope = try? JSONDecoder().decode(Envelope.self, from: data) {
            text = envelope.error?.message ?? envelope.message
        }
        if text == nil, let raw = String(data: data, encoding: .utf8) {
            text = raw
        }
        guard var result = text?.trimmingCharacters(in: .whitespacesAndNewlines), !result.isEmpty else { return nil }
        if result.count > 200 {
            result = String(result.prefix(200)) + "…"
        }
        return result
    }
}

import Foundation

/// What one Claude turn used, by the API's own counts.
public struct ClaudeUsage: Sendable, Equatable {
    /// Input read neither from the cache nor written to it.
    public var input = 0
    public var cacheWrite = 0
    public var cacheRead = 0
    /// Output, thinking included.
    public var output = 0

    public init(input: Int = 0, cacheWrite: Int = 0, cacheRead: Int = 0, output: Int = 0) {
        self.input = input
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
        self.output = output
    }

    public static func + (a: Self, b: Self) -> Self {
        Self(input: a.input + b.input, cacheWrite: a.cacheWrite + b.cacheWrite, cacheRead: a.cacheRead + b.cacheRead, output: a.output + b.output)
    }
}

/// Claude over the Messages API (raw HTTP: there is no Swift SDK), streamed, with the app's tools.
/// Thinking stays adaptive; each turn's content blocks are kept as its record and sent back unchanged, since a
/// thinking block is bound to the exact history before it. Tool calls go out only once the turn has ended well:
/// a refusal or a cut-off turn runs none of them.
public struct ClaudeProvider: LLMProvider {
    public enum Failure: Error, Equatable {
        case http(status: Int, message: String)
        case refused(category: String?)
        /// The answer hit max_tokens while a tool call was being written.
        case cutOff
        case stream(String)
    }

    /// Haiku 5.5: on the 60 commands of the S3 gate it did as well as Sonnet 5.5 (and, measured on 05.11, at a twentieth of
    /// its price); Sonnet and Opus stay one click away in the chat's menu.
    public static let defaultModel = "claude-haiku-5-5"

    /// The models the chat offers, cheapest first.
    public static let choices: [(id: String, title: String)] = [
        ("claude-haiku-5-5", "Haiku 5.5 · самый дешёвый"),
        ("claude-sonnet-5-5", "Sonnet 5.5"),
        ("claude-opus-5-5", "Opus 5.5 · самый дорогой"),
    ]
    /// Models that take server-side fallbacks on a refusal (`fallbacks: "default"`).
    static let fallbackModels: Set<String> = ["claude-opus-5-5", "claude-opus-5", "claude-fable-5-1", "claude-sonnet-5-5"]

    public let name = "claude"
    public var seesImages: Bool { true }
    public let model: String
    private let key: String
    private let onUsage: (@Sendable (ClaudeUsage) -> Void)?

    /// `onUsage` gets the counts of each turn once it has ended.
    public init(model: String = Self.defaultModel, key: String, onUsage: (@Sendable (ClaudeUsage) -> Void)? = nil) {
        self.model = model
        self.key = key
        self.onUsage = onUsage
    }

    public func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
        let request = request(conversation, tools: tools)
        let onUsage = onUsage
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await WebSession.shared.bytes(for: try request.get())
                    guard let http = response as? HTTPURLResponse else { throw Failure.stream("no HTTP response") }
                    guard http.statusCode == 200 else {
                        var data = Data()
                        for try await byte in bytes { data.append(byte) }
                        throw Failure.http(status: http.statusCode, message: Self.errorMessage(data))
                    }
                    for try await event in Self.events(bytes.lines, onUsage: onUsage) { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func request(_ conversation: Conversation, tools: [ToolSpec]) -> Result<URLRequest, any Error> {
        Result {
            var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            if Self.fallbackModels.contains(model) {
                request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            }
            request.httpBody = try JSONEncoder().encode(body(conversation, tools: tools))
            return request
        }
    }

    func body(_ conversation: Conversation, tools: [ToolSpec]) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model), "max_tokens": 64000, "stream": true, "system": .string(conversation.system),
            // Effort is set: on Claude Opus 5.5 its default is medium, and tool work in a chat needs no more.
            "thinking": ["type": "adaptive"], "output_config": ["effort": "medium"],
            // Tools and system prompt run to thousands of tokens and every round of every message resends them, and
            // the history only grows at its end: the marker puts the breakpoint after the newest block, so each round
            // reads what the last one wrote (a read costs 0.05x of input on Opus 5.5, a write 1.25x).
            "cache_control": ["type": "ephemeral"],
            "tools": .array(tools.map { tool in
                [
                    "name": .string(tool.name), "description": .string(tool.description), "input_schema": tool.parameters,
                    "eager_input_streaming": true,
                ]
            }),
            "messages": .array(Self.messages(conversation)),
        ]
        if Self.fallbackModels.contains(model) { body["fallbacks"] = "default" }
        return .object(body)
    }

    private static func imageBlock(_ image: ChatImage) -> JSONValue {
        ["type": "image", "source": ["type": "base64", "media_type": .string(image.mediaType), "data": .string(image.data.base64EncodedString())]]
    }

    /// The conversation as API messages: tool results join the next user message, as one message holding all
    /// results of a turn; an assistant turn goes back as its record when there is one.
    static func messages(_ conversation: Conversation) -> [JSONValue] {
        var messages: [(role: String, content: [JSONValue])] = []
        func add(_ role: String, _ blocks: [JSONValue]) {
            if role == "user", messages.last?.role == "user" {
                messages[messages.count - 1].content += blocks
            } else {
                messages.append((role, blocks))
            }
        }
        var notes: [Int: String] = [:]
        for message in conversation.messages {
            switch message.role {
            case .user:
                // Pictures come first, as the API's guidance has it.
                add("user", message.images.map(imageBlock) + [["type": "text", "text": .string(message.text)]])
            case .tool:
                var block: [String: JSONValue] = [
                    "type": "tool_result", "tool_use_id": .string(message.callID ?? ""), "content": .string(message.text),
                ]
                let result = try? JSONDecoder().decode(JSONValue.self, from: Data(message.text.utf8))
                if result?["error"] != nil { block["is_error"] = true }
                add("user", [.object(block)])
            case .assistant:
                if case .array(let blocks)? = message.record {
                    add("assistant", blocks)
                } else {
                    var blocks: [JSONValue] = message.text.isEmpty ? [] : [["type": "text", "text": .string(message.text)]]
                    blocks += message.calls.map { call in
                        ["type": "tool_use", "id": .string(call.id), "name": .string(call.name), "input": call.arguments]
                    }
                    add("assistant", blocks.isEmpty ? [["type": "text", "text": "…"]] : blocks)
                }
            case .system:
                notes[messages.count] = message.text
                messages.append(("system", []))
            }
        }
        return messages.enumerated().map { index, message in
            if let note = notes[index] { return ["role": "system", "content": .string(note)] }
            return ["role": .string(message.role), "content": .array(message.content)]
        }
    }

    /// The assistant events of a stream of server-sent event lines. Only the `data:` lines matter: each holds one
    /// JSON event that names its own type.
    static func events<Lines: AsyncSequence & Sendable>(_ lines: Lines, onUsage: (@Sendable (ClaudeUsage) -> Void)? = nil)
        -> AsyncThrowingStream<AssistantEvent, any Error>
    where Lines.Element == String {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var turn = Turn()
                    for try await line in lines where line.hasPrefix("data:") {
                        let event = try JSONDecoder().decode(JSONValue.self, from: Data(line.dropFirst(5).utf8))
                        if let text = try turn.take(event) { continuation.yield(.text(text)) }
                    }
                    onUsage?(turn.usage)
                    for event in try turn.finish() { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One assistant turn as its events come in.
    private struct Turn {
        private struct Block {
            var start: JSONValue
            var text = ""
            var input = ""
            var thinking = ""
            var signature = ""
        }
        private var blocks: [Int: Block] = [:]
        private(set) var usage = ClaudeUsage()
        private var stop: String?
        private var category: String?

        /// Takes one event; returns text to show at once.
        mutating func take(_ event: JSONValue) throws -> String? {
            let index = event["index"]?.number.map { Int($0) } ?? -1
            switch event["type"]?.string {
            case "content_block_start":
                blocks[index] = Block(start: event["content_block"] ?? .null)
            case "content_block_delta":
                guard let delta = event["delta"] else { return nil }
                switch delta["type"]?.string {
                case "text_delta":
                    let text = delta["text"]?.string ?? ""
                    blocks[index]?.text += text
                    return text
                case "input_json_delta": blocks[index]?.input += delta["partial_json"]?.string ?? ""
                case "thinking_delta": blocks[index]?.thinking += delta["thinking"]?.string ?? ""
                case "signature_delta": blocks[index]?.signature += delta["signature"]?.string ?? ""
                default: break
                }
            case "message_start":
                if let counts = event["message"]?["usage"] { read(counts) }
            case "message_delta":
                if let counts = event["usage"] { read(counts) }
                stop = event["delta"]?["stop_reason"]?.string ?? stop
                category = event["delta"]?["stop_details"]?["category"]?.string ?? category
            case "error":
                throw Failure.stream(event["error"]?["message"]?.string ?? "stream error")
            default:
                break
            }
            return nil
        }

        /// Counts the API sends at the start and again, cumulative, at the end; only the ones present are taken.
        private mutating func read(_ counts: JSONValue) {
            if let n = counts["input_tokens"]?.number { usage.input = Int(n) }
            if let n = counts["cache_creation_input_tokens"]?.number { usage.cacheWrite = Int(n) }
            if let n = counts["cache_read_input_tokens"]?.number { usage.cacheRead = Int(n) }
            if let n = counts["output_tokens"]?.number { usage.output = Int(n) }
        }

        /// The turn's calls and record, or why it must not go on.
        func finish() throws -> [AssistantEvent] {
            if stop == "refusal" { throw Failure.refused(category: category) }
            var calls: [AssistantEvent] = []
            var record: [JSONValue] = []
            for index in blocks.keys.sorted() {
                guard let block = blocks[index] else { continue }
                switch block.start["type"]?.string {
                case "text":
                    record.append(["type": "text", "text": .string(block.text)])
                case "thinking":
                    record.append(["type": "thinking", "thinking": .string(block.thinking), "signature": .string(block.signature)])
                case "tool_use":
                    let id = block.start["id"]?.string ?? ""
                    let name = block.start["name"]?.string ?? ""
                    let text = block.input.isEmpty ? "{}" : block.input
                    let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
                    let input: JSONValue
                    if case .object? = parsed { input = parsed! } else { input = [:] }
                    // Unreadable arguments go to the tool as they came, so its error tells the model what to fix.
                    let arguments: JSONValue = input == [:] && text != "{}" ? ["INVALID_JSON": .string(text)] : input
                    calls.append(.call(ToolCall(id: id, name: name, arguments: arguments)))
                    record.append(["type": "tool_use", "id": .string(id), "name": .string(name), "input": input])
                default:
                    // Redacted thinking, fallback markers and anything newer go back exactly as they came.
                    record.append(block.start)
                }
            }
            if stop == "max_tokens", !calls.isEmpty { throw Failure.cutOff }
            return calls + [.record(.array(record))]
        }
    }

    private static func errorMessage(_ data: Data) -> String {
        let body = try? JSONDecoder().decode(JSONValue.self, from: data)
        return body?["error"]?["message"]?.string ?? String(decoding: data, as: UTF8.self)
    }
}

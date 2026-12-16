import Foundation

/// Any service that speaks the OpenAI chat-completions protocol, with the tools as functions and the answer streamed: most of the free
/// ones (OpenRouter, Gemini, Groq, Mistral, Cerebras, GitHub Models, NVIDIA, Hugging Face), a model on this Mac under Ollama or LM
/// Studio, and an API of the person's own. A tool call is held back until its turn has ended, as the other providers do.
public struct OpenAICompatibleProvider: LLMProvider {
    public enum Failure: Error, Equatable {
        case http(status: Int, message: String)
        /// The model does not take tools, and the assistant has nothing to do without them.
        case noTools(model: String)
        /// The answer hit its length while a tool call was being written.
        case cutOff
        case stream(String)
        case notRunning(String)
    }

    public let name: String
    public let model: String
    private let base: URL
    private let key: String?
    private let headers: [String: String]
    private let toolNames: Bool
    private let session: URLSession
    private let retryPause: @Sendable (Int) -> TimeInterval
    private let quirks = Quirks()

    /// `base` is the API root that `chat/completions` goes under. `toolNames` has each tool result carry the tool's name too, which a
    /// few services ask for. A request the service turns away for rate (429) or load (503) is tried again up to three times, after
    /// the pause the service names or `retryPause` gives for the try.
    public init(
        name: String, base: URL, model: String, key: String? = nil, headers: [String: String] = [:], toolNames: Bool = false,
        session: URLSession = WebSession.shared, retryPause: @escaping @Sendable (Int) -> TimeInterval = { min(30, 4 * Double($0 + 1)) }
    ) {
        self.name = name
        self.base = base
        self.model = model
        self.key = key
        self.headers = headers
        self.toolNames = toolNames
        self.session = session
        self.retryPause = retryPause
    }

    public func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
        let (session, model, retryPause, quirks) = (session, model, retryPause, quirks)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var tries = 0
                    while true {
                        let (bytes, response) = try await Self.send(request(conversation, tools: tools).get(), through: session, from: base)
                        guard let http = response as? HTTPURLResponse else { throw Failure.stream("no HTTP response") }
                        if http.statusCode == 200 {
                            for try await event in Self.events(bytes.lines) { continuation.yield(event) }
                            break
                        }
                        var data = Data()
                        for try await byte in bytes { data.append(byte) }
                        // A model that wants max_completion_tokens, or no temperature, says so: ask again as it wants, and the next
                        // question of this provider is asked so at once.
                        if http.statusCode == 400, tries < 3, quirks.learn(from: Self.refusal(status: 400, data: data, model: model)) {
                            tries += 1
                            continue
                        }
                        // A free tier that is out of turns says so with 429 or 503, or, as Pollinations does, with 402 and the seconds in its
                        // words ("Retry after 38s").
                        if [429, 503].contains(http.statusCode) || (http.statusCode == 402 && Self.secondsToWait(in: data) != nil), tries < 3 {
                            let asked = http.value(forHTTPHeaderField: "retry-after").flatMap(Double.init) ?? Self.secondsToWait(in: data)
                            try await Task.sleep(for: .seconds(asked.map { min($0, 60) } ?? retryPause(tries)))
                            tries += 1
                            continue
                        }
                        throw Self.refusal(status: http.statusCode, data: data, model: model)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func send(_ request: URLRequest, through session: URLSession, from base: URL) async throws -> (URLSession.AsyncBytes, URLResponse) {
        do {
            return try await session.bytes(for: request)
        } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .cannotFindHost {
            throw Failure.notRunning(base.absoluteString)
        }
    }

    private func request(_ conversation: Conversation, tools: [ToolSpec]) -> Result<URLRequest, any Error> {
        Result {
            var request = URLRequest(url: base.appending(path: "chat/completions"))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization") }
            for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
            // The first answer may wait for a model to load from disk or for a queue.
            request.timeoutInterval = 600
            request.httpBody = try JSONEncoder().encode(body(conversation, tools: tools))
            return request
        }
    }

    func body(_ conversation: Conversation, tools: [ToolSpec]) -> JSONValue {
        var body: [String: JSONValue] = ["model": .string(model), "stream": true, "messages": .array(messages(conversation))]
        let asked = quirks.state
        if !asked.noTemperature { body["temperature"] = 0 }
        body[asked.completionTokens ? "max_completion_tokens" : "max_tokens"] = 4096
        if !tools.isEmpty {
            body["tools"] = .array(tools.map { tool in
                ["type": "function", "function": ["name": .string(tool.name), "description": .string(tool.description), "parameters": tool.parameters]]
            })
        }
        return .object(body)
    }

    /// The conversation as chat messages. A note from the app goes in as a message of the person's, marked as the app's: a system
    /// message in the middle of a talk is refused by some templates.
    func messages(_ conversation: Conversation) -> [JSONValue] {
        var names: [String: String] = [:]
        var messages: [JSONValue] = [["role": "system", "content": .string(conversation.system)]]
        for message in conversation.messages {
            switch message.role {
            case .user:
                messages.append(["role": "user", "content": .string(message.text)])
            case .system:
                messages.append(["role": "user", "content": .string("(A note from the app, not from the person.)\n" + message.text)])
            case .assistant:
                var turn: [String: JSONValue] = ["role": "assistant", "content": message.text.isEmpty ? .null : .string(message.text)]
                if !message.calls.isEmpty {
                    for call in message.calls { names[call.id] = call.name }
                    turn["tool_calls"] = .array(message.calls.map { call in
                        [
                            "id": .string(call.id), "type": "function",
                            "function": ["name": .string(call.name), "arguments": .string(Self.text(of: call.arguments))],
                        ]
                    })
                }
                messages.append(.object(turn))
            case .tool:
                var result: [String: JSONValue] = ["role": "tool", "tool_call_id": .string(message.callID ?? ""), "content": .string(message.text)]
                if toolNames { result["name"] = .string(names[message.callID ?? ""] ?? "") }
                messages.append(.object(result))
            }
        }
        return messages
    }

    private static func text(of value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// The assistant events of a stream of server-sent event lines: words as they come, minus what a model thinks aloud between
    /// `<think>` tags, and the calls once the stream has ended.
    static func events<Lines: AsyncSequence & Sendable>(_ lines: Lines) -> AsyncThrowingStream<AssistantEvent, any Error>
    where Lines.Element == String {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var calls: [Call] = []
                    var finish: String?
                    var thinking = ThinkFilter()
                    var plain = ""
                    var streamed = false
                    for try await line in lines {
                        // A service that ignores `stream` answers with one JSON object: kept to be read at the end.
                        guard line.hasPrefix("data:") else {
                            if !streamed, plain.count < 1_000_000 { plain += line + "\n" }
                            continue
                        }
                        streamed = true
                        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if payload == "[DONE]" { break }
                        guard let chunk = try? JSONDecoder().decode(JSONValue.self, from: Data(payload.utf8)) else { continue }
                        if let error = chunk["error"] { throw Failure.stream(Self.message(of: error)) }
                        guard case .array(let choices)? = chunk["choices"], let choice = choices.first else { continue }
                        if let text = choice["delta"]?["content"]?.string {
                            let shown = thinking.filter(text)
                            if !shown.isEmpty { continuation.yield(.text(shown)) }
                        }
                        if case .array(let found)? = choice["delta"]?["tool_calls"] { for call in found { Call.take(call, into: &calls) } }
                        if let reason = choice["finish_reason"]?.string { finish = reason }
                    }
                    if !streamed, let reply = try? JSONDecoder().decode(JSONValue.self, from: Data(plain.utf8)) {
                        if let error = reply["error"] { throw Failure.stream(Self.message(of: error)) }
                        if case .array(let choices)? = reply["choices"], let message = choices.first?["message"] {
                            if let text = message["content"]?.string, !text.isEmpty { continuation.yield(.text(thinking.filter(text))) }
                            if case .array(let found)? = message["tool_calls"] { for call in found { Call.take(call, into: &calls) } }
                        }
                    }
                    let rest = thinking.finish()
                    if !rest.isEmpty { continuation.yield(.text(rest)) }
                    if finish == "length", calls.contains(where: { $0.arguments.isEmpty || (try? JSONDecoder().decode(JSONValue.self, from: Data($0.arguments.utf8))) == nil }) {
                        throw Failure.cutOff
                    }
                    for call in calls { continuation.yield(.call(call.made)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One call as its pieces arrive: its name and id with the first, the arguments as text in as many as the service likes.
    private struct Call {
        var id: String?
        var name = ""
        var arguments = ""
        var index: Int?

        var made: ToolCall {
            let parsed = arguments.isEmpty ? JSONValue.object([:]) : (try? JSONDecoder().decode(JSONValue.self, from: Data(arguments.utf8)))
            return ToolCall(id: id ?? "call_" + UUID().uuidString.prefix(8).lowercased(), name: name, arguments: parsed ?? .string(arguments))
        }

        /// Adds a piece of a call to the calls so far: to the one with its index, unless it names another call there (a service that
        /// numbers every call 0), or to the last when it carries no index.
        static func take(_ piece: JSONValue, into calls: inout [Call]) {
            let function = piece["function"]
            let name = function?["name"]?.string ?? ""
            var target: Int?
            if let index = piece["index"]?.number.map({ Int($0) }) { target = calls.lastIndex { $0.index == index } }
            else if name.isEmpty { target = calls.indices.last }
            if let found = target, !name.isEmpty, !calls[found].name.isEmpty,
                piece["id"]?.string != calls[found].id || !calls[found].arguments.isEmpty
            {
                target = nil
            }
            let at: Int
            if let target {
                at = target
            } else {
                calls.append(Call(index: piece["index"]?.number.map { Int($0) }))
                at = calls.count - 1
            }
            if let id = piece["id"]?.string, !id.isEmpty { calls[at].id = id }
            if !name.isEmpty { calls[at].name = name }
            switch function?["arguments"] {
            case .string(let more)?: calls[at].arguments += more
            case .object(let members)?: calls[at].arguments = OpenAICompatibleProvider.text(of: .object(members))
            default: break
            }
        }
    }

    /// Takes out what a model thinks between `<think>` and `</think>`, in pieces of any size.
    private struct ThinkFilter {
        private var inside = false
        private var held = ""

        mutating func filter(_ piece: String) -> String {
            var text = held + piece
            held = ""
            var shown = ""
            while !text.isEmpty {
                let tag = inside ? "</think>" : "<think>"
                if let found = text.range(of: tag) {
                    if !inside { shown += text[..<found.lowerBound] }
                    text = String(text[found.upperBound...])
                    inside.toggle()
                } else {
                    // The end may be the start of the tag: wait for the next piece.
                    let keep = (1..<tag.count).reversed().first { text.hasSuffix(tag.prefix($0)) } ?? 0
                    if !inside { shown += text.dropLast(keep) }
                    held = String(text.suffix(keep))
                    text = ""
                }
            }
            return shown
        }

        /// What was held back at the end of the stream, when it was not a tag after all.
        mutating func finish() -> String {
            defer { held = "" }
            return inside ? "" : held
        }
    }

    /// The seconds a refusal asks to wait, from "Retry after 38s" or "retry in 12 seconds"; nil when it names none.
    static func secondsToWait(in data: Data) -> Double? {
        let text = String(decoding: data, as: UTF8.self)
        guard let match = text.range(of: #"(?i)retry (?:after|in) (\d+(?:\.\d+)?)\s*s"#, options: .regularExpression) else { return nil }
        let digits = text[match].drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." }
        return Double(digits)
    }

    /// What a model has said it does not take, kept for the next request of this provider.
    private final class Quirks: @unchecked Sendable {
        struct State { var noTemperature = false, completionTokens = false }
        private let lock = NSLock()
        private var value = State()

        var state: State { lock.withLock { value } }

        /// Notes what a refusal says, and whether it said something new that the request can be changed for.
        func learn(from failure: Failure) -> Bool {
            guard case .http(_, let message) = failure else { return false }
            let lower = message.lowercased()
            return lock.withLock {
                if lower.contains("max_tokens"), lower.contains("max_completion_tokens"), !value.completionTokens {
                    value.completionTokens = true
                    return true
                }
                if lower.contains("temperature"), lower.contains("support") || lower.contains("default"), !value.noTemperature {
                    value.noTemperature = true
                    return true
                }
                return false
            }
        }
    }

    private static func message(of error: JSONValue) -> String {
        error["message"]?.string ?? error.string ?? "\(error)"
    }

    private static func refusal(status: Int, data: Data, model: String) -> Failure {
        let reply = try? JSONDecoder().decode(JSONValue.self, from: data)
        var first = reply
        if case .array(let items)? = reply { first = items.first }
        let message = first?["error"].map(message(of:)) ?? first?["message"]?.string ?? first?["detail"]?.string ?? String(decoding: data, as: UTF8.self)
        let lower = message.lowercased()
        if [400, 404, 422].contains(status), lower.contains("tool"), lower.contains("support") || lower.contains("not enabled") || lower.contains("no endpoints") {
            return .noTools(model: model)
        }
        return .http(status: status, message: message)
    }
}

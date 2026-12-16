import Foundation

/// A model running on this Mac under Ollama, through its chat API with the app's tools. Nothing leaves the
/// machine and nothing is billed; how well a model carries the tools is for `assistant-eval` to say.
/// Tool calls leave only once the turn has ended, as with Claude.
public struct OllamaProvider: LLMProvider {
    public enum Failure: Error, Equatable {
        /// Nothing answers at the address: Ollama is not running.
        case notRunning
        case http(status: Int, message: String)
        /// The answer ran into the length limit while a tool call was being written.
        case cutOff
        case stream(String)
    }

    public static let defaultModel = "qwen2.5:latest"
    public static let defaultAddress = URL(string: "http://localhost:11434")!

    public let name = "ollama"
    public let model: String
    private let address: URL
    /// The window the model is asked to keep: it holds the tools, the project tree and a few rounds.
    private let contextTokens = 12288

    public init(model: String = Self.defaultModel, address: URL = Self.defaultAddress) {
        self.model = model
        self.address = address
    }

    /// The models installed under Ollama, by name; empty when it is not running.
    public static func installed(at address: URL = defaultAddress) async -> [String] {
        var request = URLRequest(url: address.appending(path: "api/tags"))
        request.timeoutInterval = 2
        guard let (data, _) = try? await WebSession.shared.data(for: request),
            case .array(let models)? = (try? JSONDecoder().decode(JSONValue.self, from: data))?["models"]
        else { return [] }
        return models.compactMap { $0["name"]?.string }.sorted()
    }

    public func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
        let address = address
        let body = body(conversation, tools: tools)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = URLRequest(url: address.appending(path: "api/chat"))
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "content-type")
                    // A first answer may wait for the model to load from disk.
                    request.timeoutInterval = 600
                    request.httpBody = try JSONEncoder().encode(body)
                    let (bytes, response) = try await Self.session(request)
                    guard let http = response as? HTTPURLResponse else { throw Failure.stream("no HTTP response") }
                    guard http.statusCode == 200 else {
                        var data = Data()
                        for try await byte in bytes { data.append(byte) }
                        throw Failure.http(status: http.statusCode, message: Self.errorMessage(data))
                    }
                    for try await event in Self.events(bytes.lines) { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func session(_ request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        do {
            return try await WebSession.shared.bytes(for: request)
        } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .cannotFindHost {
            throw Failure.notRunning
        }
    }

    func body(_ conversation: Conversation, tools: [ToolSpec]) -> JSONValue {
        [
            "model": .string(model), "stream": true, "think": false,
            // Greedy: the same words give the same call. The window holds the tools, the project tree and a few rounds
            // (Ollama's own default is smaller on some versions and would cut the tools off silently); an answer
            // runs 512 tokens at most, so a model that never ends its turn cannot run to the end of the window.
            "options": ["temperature": 0, "num_ctx": .number(Double(contextTokens)), "num_predict": 512],
            "messages": .array(Self.messages(conversation)),
            "tools": .array(tools.map { tool in
                [
                    "type": "function",
                    "function": ["name": .string(tool.name), "description": .string(tool.description), "parameters": tool.parameters],
                ]
            }),
        ]
    }

    /// The conversation as Ollama messages. Notes from the app go in as system messages; Ollama's templates fold
    /// those into the system prompt.
    static func messages(_ conversation: Conversation) -> [JSONValue] {
        var names: [String: String] = [:]
        var messages: [JSONValue] = [["role": "system", "content": .string(conversation.system)]]
        for message in conversation.messages {
            switch message.role {
            case .user:
                messages.append(["role": "user", "content": .string(message.text)])
            case .system:
                messages.append(["role": "system", "content": .string(message.text)])
            case .assistant:
                var turn: [String: JSONValue] = ["role": "assistant", "content": .string(message.text)]
                if !message.calls.isEmpty {
                    for call in message.calls { names[call.id] = call.name }
                    turn["tool_calls"] = .array(message.calls.map { call in
                        ["id": .string(call.id), "function": ["name": .string(call.name), "arguments": call.arguments]]
                    })
                }
                messages.append(.object(turn))
            case .tool:
                messages.append([
                    "role": "tool", "content": .string(message.text), "tool_name": .string(names[message.callID ?? ""] ?? ""),
                ])
            }
        }
        return messages
    }

    /// The assistant events of a stream of newline-delimited JSON: words as they come and the calls at the end.
    static func events<Lines: AsyncSequence & Sendable>(_ lines: Lines)
        -> AsyncThrowingStream<AssistantEvent, any Error>
    where Lines.Element == String {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var calls: [ToolCall] = []
                    var finished = false
                    for try await line in lines where !line.isEmpty {
                        let chunk = try JSONDecoder().decode(JSONValue.self, from: Data(line.utf8))
                        if let error = chunk["error"]?.string { throw Failure.stream(error) }
                        if let text = chunk["message"]?["content"]?.string, !text.isEmpty { continuation.yield(.text(text)) }
                        if case .array(let found)? = chunk["message"]?["tool_calls"] {
                            for call in found {
                                guard let function = call["function"], let name = function["name"]?.string else { continue }
                                calls.append(ToolCall(
                                    id: call["id"]?.string ?? "ollama_" + UUID().uuidString.prefix(8).lowercased(), name: name,
                                    arguments: function["arguments"] ?? [:]))
                            }
                        }
                        if case .bool(true)? = chunk["done"] {
                            finished = true
                            if chunk["done_reason"]?.string == "length", !calls.isEmpty { throw Failure.cutOff }
                        }
                    }
                    guard finished else { throw Failure.stream("the answer stopped before its end") }
                    for call in calls { continuation.yield(.call(call)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func errorMessage(_ data: Data) -> String {
        (try? JSONDecoder().decode(JSONValue.self, from: data))?["error"]?.string ?? String(decoding: data, as: UTF8.self)
    }
}

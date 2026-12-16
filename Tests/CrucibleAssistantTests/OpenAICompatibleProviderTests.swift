import Foundation
import Testing

@testable import CrucibleAssistant

/// A service that answers from memory, one scripted reply to each request in turn, and a note of the requests.
private final class StubService: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = ""
        var failure: URLError?
    }

    nonisolated(unsafe) static var replies: [Reply] = []
    nonisolated(unsafe) static var requests: [URLRequest] = []

    static func session(_ replies: [Reply]) -> URLSession {
        (Self.replies, Self.requests) = (replies, [])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubService.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var seen = request
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            seen.httpBody = data
        }
        Self.requests.append(seen)
        let reply = Self.replies.isEmpty ? Reply(status: 500, body: "no reply left") : Self.replies.removeFirst()
        if let failure = reply.failure {
            client?.urlProtocol(self, didFailWithError: failure)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct OpenAICompatibleProviderTests {
    private let base = URL(string: "https://api.example.test/v1")!
    private let set = ToolSpec(
        name: "set_parameter", description: "Set one parameter.",
        parameters: ["type": "object", "properties": ["value": ["type": "string"]], "required": ["value"]])
    private let talk = Conversation(system: "S", messages: [ChatMessage(role: .user, text: "hi")])

    private func provider(_ replies: [StubService.Reply], key: String? = "k-test", toolNames: Bool = false) -> OpenAICompatibleProvider {
        OpenAICompatibleProvider(
            name: "stub", base: base, model: "m-1", key: key, headers: ["X-Title": "Crucible"], toolNames: toolNames,
            session: StubService.session(replies), retryPause: { _ in 0 })
    }

    private func events(_ provider: OpenAICompatibleProvider, _ conversation: Conversation? = nil) async throws -> [AssistantEvent] {
        var found: [AssistantEvent] = []
        for try await event in provider.respond(conversation ?? talk, tools: [set]) { found.append(event) }
        return found
    }

    private func stream(_ chunks: [String]) -> String { chunks.map { "data: \($0)\n\n" }.joined() + "data: [DONE]\n\n" }

    private func lines(_ chunks: [String]) -> AsyncStream<String> {
        AsyncStream { continuation in
            for chunk in chunks { continuation.yield("data: \(chunk)") }
            continuation.finish()
        }
    }

    private func read(_ chunks: [String]) async throws -> [AssistantEvent] {
        var found: [AssistantEvent] = []
        for try await event in OpenAICompatibleProvider.events(lines(chunks)) { found.append(event) }
        return found
    }

    @Test func theRequestIsTheChatCompletionsLayoutWithTheToolsAsFunctions() async throws {
        let service = provider([.init(body: stream(["{\"choices\":[{\"delta\":{\"content\":\"ok\"},\"finish_reason\":\"stop\"}]}"]))])
        _ = try await events(service)
        let request = try #require(StubService.requests.first)
        #expect(request.url == URL(string: "https://api.example.test/v1/chat/completions") && request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "authorization") == "Bearer k-test" && request.value(forHTTPHeaderField: "X-Title") == "Crucible")
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(request.httpBody))
        #expect(body["model"] == "m-1" && body["stream"] == true && body["temperature"] == 0 && body["max_tokens"] == 4096)
        #expect(body["tools"] == [["type": "function", "function": ["name": "set_parameter", "description": "Set one parameter.", "parameters": set.parameters]]])
    }

    @Test func aServiceThatNeedsNoKeyIsSentNone() async throws {
        _ = try await events(provider([.init(body: stream([]))], key: nil))
        #expect(StubService.requests.first?.value(forHTTPHeaderField: "authorization") == nil)
    }

    @Test func theConversationBecomesChatMessagesWithCallsAsFunctionsAndNotesAsTheAppsWords() {
        let call = ToolCall(id: "call_1", name: "set_parameter", arguments: ["value": "1 m", "a": 1])
        let conversation = Conversation(system: "S", messages: [
            ChatMessage(role: .user, text: "hi"),
            ChatMessage(role: .assistant, text: "", calls: [call]),
            ChatMessage(role: .tool, text: "{\"ok\":true}", callID: "call_1"),
            ChatMessage(role: .system, text: "tree"),
            ChatMessage(role: .assistant, text: "Готово."),
        ])
        let plain = provider([]).messages(conversation)
        #expect(plain == [
            ["role": "system", "content": "S"], ["role": "user", "content": "hi"],
            ["role": "assistant", "content": .null, "tool_calls": [["id": "call_1", "type": "function", "function": ["name": "set_parameter", "arguments": "{\"a\":1,\"value\":\"1 m\"}"]]]],
            ["role": "tool", "tool_call_id": "call_1", "content": "{\"ok\":true}"],
            ["role": "user", "content": "(A note from the app, not from the person.)\ntree"],
            ["role": "assistant", "content": "Готово."],
        ])
        #expect(provider([], toolNames: true).messages(conversation)[3]["name"] == "set_parameter")
    }

    @Test func wordsAndACallInPiecesAreReadAsAnswersAndACall() async throws {
        let found = try await read([
            "{\"choices\":[{\"delta\":{\"role\":\"assistant\",\"content\":\"Ставлю\"},\"finish_reason\":null}]}",
            "{\"choices\":[{\"delta\":{\"content\":\" длину.\"}}]}",
            "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_9\",\"type\":\"function\",\"function\":{\"name\":\"set_parameter\",\"arguments\":\"\"}}]}}]}",
            "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{\\\"val\"}}]}}]}",
            "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"ue\\\":\\\"2 m\\\"}\"}}]}}]}",
            "{\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}",
        ])
        #expect(found == [.text("Ставлю"), .text(" длину."), .call(ToolCall(id: "call_9", name: "set_parameter", arguments: ["value": "2 m"]))])
    }

    @Test func aCallWholeInOneChunkAndArgumentsGivenAsAnObjectAreTakenAndAnIdIsMadeWhenNoneCame() async throws {
        let found = try await read([
            "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"function\":{\"name\":\"set_parameter\",\"arguments\":{\"value\":\"3 m\"}}}]},\"finish_reason\":\"tool_calls\"}]}"
        ])
        guard case .call(let call)? = found.first, found.count == 1 else { Issue.record("\(found)"); return }
        #expect(call.name == "set_parameter" && call.arguments == ["value": "3 m"] && call.id.hasPrefix("call_") && call.id.count > 5)
    }

    @Test func aServiceThatNumbersEveryCallZeroStillGivesEachItsOwn() async throws {
        let found = try await read([
            "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"a\",\"function\":{\"name\":\"scene\",\"arguments\":\"{}\"}}]}}]}",
            "{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"b\",\"function\":{\"name\":\"set_parameter\",\"arguments\":\"{\\\"value\\\":\\\"1 m\\\"}\"}}]}}]}",
        ])
        #expect(found == [.call(ToolCall(id: "a", name: "scene", arguments: [:])), .call(ToolCall(id: "b", name: "set_parameter", arguments: ["value": "1 m"]))])
    }

    @Test func whatAModelThinksBetweenTagsIsLeftOutWhereverTheTagIsCut() async throws {
        let found = try await read([
            "{\"choices\":[{\"delta\":{\"content\":\"<thi\"}}]}", "{\"choices\":[{\"delta\":{\"content\":\"nk>hmm, a < b\"}}]}",
            "{\"choices\":[{\"delta\":{\"content\":\"</th\"}}]}", "{\"choices\":[{\"delta\":{\"content\":\"ink>Ответ <3\"}}]}",
        ])
        #expect(found.map { if case .text(let words) = $0 { words } else { "?" } }.joined() == "Ответ <3")
    }

    @Test func aServiceThatIgnoresStreamAndAnswersWithOneJSONIsReadAsWellAndItsErrorIsNamed() async throws {
        let whole = "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"Готово.\",\"tool_calls\":[{\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\"set_parameter\",\"arguments\":\"{\\\"value\\\":\\\"2 m\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}"
        let found = try await events(provider([.init(body: whole)]))
        #expect(found == [.text("Готово."), .call(ToolCall(id: "c1", name: "set_parameter", arguments: ["value": "2 m"]))])
        await #expect(throws: OpenAICompatibleProvider.Failure.stream("model is busy")) {
            _ = try await events(provider([.init(body: "{\"error\":{\"message\":\"model is busy\"}}")]))
        }
    }

    @Test func aCallCutShortByTheLengthIsAFailureAndAnErrorChunkFailsTheStream() async throws {
        await #expect(throws: OpenAICompatibleProvider.Failure.cutOff) {
            _ = try await read(["{\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"a\",\"function\":{\"name\":\"scene\",\"arguments\":\"{\\\"val\"}}]},\"finish_reason\":\"length\"}]}"])
        }
        await #expect(throws: OpenAICompatibleProvider.Failure.stream("quota gone")) {
            _ = try await read(["{\"error\":{\"message\":\"quota gone\"}}"])
        }
    }

    @Test func aRefusedRequestSaysWhyAndAModelWithoutToolsIsNamed() async throws {
        await #expect(throws: OpenAICompatibleProvider.Failure.http(status: 401, message: "Invalid API key")) {
            _ = try await events(provider([.init(status: 401, body: "{\"error\":{\"message\":\"Invalid API key\"}}")]))
        }
        await #expect(throws: OpenAICompatibleProvider.Failure.noTools(model: "m-1")) {
            _ = try await events(provider([.init(status: 400, body: "{\"error\":{\"message\":\"registry.ollama.ai/library/gemma3 does not support tools\"}}")]))
        }
        // Gemini wraps its errors in a list.
        await #expect(throws: OpenAICompatibleProvider.Failure.http(status: 400, message: "API key not valid")) {
            _ = try await events(provider([.init(status: 400, body: "[{\"error\":{\"message\":\"API key not valid\"}}]")]))
        }
    }

    @Test func aRequestTurnedAwayForRateIsTriedAgainThreeTimesAndThenFails() async throws {
        let ok = StubService.Reply(body: stream(["{\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}"]))
        let found = try await events(provider([.init(status: 429, headers: ["Retry-After": "0"]), .init(status: 503), ok]))
        #expect(found == [.text("ok")] && StubService.requests.count == 3)
        await #expect(throws: OpenAICompatibleProvider.Failure.http(status: 429, message: "slow down")) {
            _ = try await events(provider(Array(repeating: .init(status: 429, body: "slow down"), count: 6)))
        }
        #expect(StubService.requests.count == 4, "the first try and three more")
    }

    @Test func aFreeTierThatSaysHowLongToWaitIsWaitedForEvenWhenItAnswersWith402() async throws {
        #expect(OpenAICompatibleProvider.secondsToWait(in: Data("Free limit reached: 1 reply every 45 seconds per network. Retry after 38s, or get unlimited".utf8)) == 38)
        #expect(OpenAICompatibleProvider.secondsToWait(in: Data("rate limited, retry in 12.5 seconds".utf8)) == 12.5 && OpenAICompatibleProvider.secondsToWait(in: Data("payment required".utf8)) == nil)
        let ok = StubService.Reply(body: stream(["{\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}"]))
        let limited = StubService.Reply(status: 402, body: "{\"error\":{\"message\":\"Free limit reached. Retry after 0s\"}}")
        #expect(try await events(provider([limited, ok])) == [.text("ok")] && StubService.requests.count == 2)
        // A 402 that names no wait is a bill, not a queue.
        await #expect(throws: OpenAICompatibleProvider.Failure.http(status: 402, message: "add credits")) {
            _ = try await events(provider([.init(status: 402, body: "{\"error\":{\"message\":\"add credits\"}}")]))
        }
    }

    @Test func aModelThatWantsMaxCompletionTokensOrNoTemperatureIsAskedAgainItsWayAndRemembered() async throws {
        let ok = StubService.Reply(body: stream(["{\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}"]))
        let tokens = StubService.Reply(status: 400, body: "{\"error\":{\"message\":\"Unsupported parameter: 'max_tokens' is not supported with this model. Use 'max_completion_tokens' instead.\"}}")
        let temperature = StubService.Reply(status: 400, body: "{\"error\":{\"message\":\"Unsupported value: 'temperature' does not support 0 with this model. Only the default (1) value is supported.\"}}")
        let service = provider([tokens, temperature, ok, ok])
        #expect(try await events(service) == [.text("ok")] && StubService.requests.count == 3)
        func body(_ index: Int) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: try #require(StubService.requests[index].httpBody)) }
        #expect(try body(0)["max_tokens"] == 4096 && body(0)["temperature"] == 0)
        #expect(try body(1)["max_tokens"] == nil && body(1)["max_completion_tokens"] == 4096 && body(1)["temperature"] == 0)
        #expect(try body(2)["max_completion_tokens"] == 4096 && body(2)["temperature"] == nil)
        // The next question is asked as the model wants at once.
        #expect(try await events(service) == [.text("ok")] && StubService.requests.count == 4)
        #expect(try body(3)["max_completion_tokens"] == 4096 && body(3)["temperature"] == nil)
    }

    @Test func aServiceThatIsNotThereIsNamedByItsAddress() async {
        await #expect(throws: OpenAICompatibleProvider.Failure.notRunning("https://api.example.test/v1")) {
            _ = try await events(provider([.init(failure: URLError(.cannotConnectToHost))]))
        }
    }
}

import Foundation
import Testing

@testable import CrucibleAssistant

@Suite struct ClaudeProviderTests {
    private let set = ToolSpec(
        name: "set_parameter", description: "Set one parameter.",
        parameters: ["type": "object", "properties": ["value": ["type": "string"]], "required": ["value"]])

    @Test func requestBodyMatchesAPI() throws {
        let c1 = ToolCall(id: "toolu_1", name: "set_parameter", arguments: ["value": "1 m"])
        let c2 = ToolCall(id: "toolu_2", name: "set_parameter", arguments: ["value": "1 kg"])
        let replayed: JSONValue = [["type": "thinking", "thinking": "", "signature": "sig"], ["type": "text", "text": "ok"]]
        let conversation = Conversation(system: "S", messages: [
            ChatMessage(role: .user, text: "hi"),
            ChatMessage(role: .assistant, text: "a", calls: [c1, c2]),
            ChatMessage(role: .tool, text: "{\"value\":\"1 m\"}", callID: "toolu_1"),
            ChatMessage(role: .tool, text: "{\"error\":\"bad unit\"}", callID: "toolu_2"),
            ChatMessage(role: .system, text: "tree"),
            ChatMessage(role: .assistant, text: "ok", record: replayed),
            ChatMessage(role: .user, text: "next"),
        ])
        let body = ClaudeProvider(model: "claude-opus-5-5", key: "k").body(conversation, tools: [set])
        #expect(body["model"] == "claude-opus-5-5" && body["stream"] == true && body["max_tokens"] == 64000)
        #expect(body["system"] == "S" && body["thinking"]?["type"] == "adaptive" && body["output_config"]?["effort"] == "medium")
        #expect(body["fallbacks"] == "default" && body["cache_control"] == ["type": "ephemeral"])
        guard case .array(let tools)? = body["tools"], case .array(let messages)? = body["messages"] else {
            Issue.record("no tools or messages in \(body)")
            return
        }
        #expect(tools.first?["input_schema"] == set.parameters && tools.first?["eager_input_streaming"] == true)
        #expect(messages.map { $0["role"]?.string ?? "" } == ["user", "assistant", "user", "system", "assistant", "user"])
        #expect(messages[1]["content"] == [["type": "text", "text": "a"],
            ["type": "tool_use", "id": "toolu_1", "name": "set_parameter", "input": ["value": "1 m"]],
            ["type": "tool_use", "id": "toolu_2", "name": "set_parameter", "input": ["value": "1 kg"]]])
        #expect(messages[2]["content"] == [
            ["type": "tool_result", "tool_use_id": "toolu_1", "content": "{\"value\":\"1 m\"}"],
            ["type": "tool_result", "tool_use_id": "toolu_2", "content": "{\"error\":\"bad unit\"}", "is_error": true]])
        #expect(messages[3]["content"] == "tree" && messages[4]["content"] == replayed)
        #expect(ClaudeProvider(model: "claude-haiku-5-5", key: "k").body(conversation, tools: [set])["fallbacks"] == nil)
        #expect(ClaudeProvider(key: "k").model == "claude-haiku-5-5" && ClaudeProvider.choices.map(\.id).contains(ClaudeProvider.defaultModel))
    }

    @Test func parsesStreamedToolUse() async throws {
        let events = try await collect([
            #"{"type":"message_start","message":{"id":"msg_1","model":"claude-opus-5-5"}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"abc"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Ставлю "}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"длину."}}"#,
            #"{"type":"content_block_stop","index":1}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_1","name":"set_parameter","input":{}}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"value\": \"2"}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":" m\"}"}}"#,
            #"{"type":"content_block_stop","index":2}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":30}}"#,
            #"{"type":"message_stop"}"#,
        ])
        let call = ToolCall(id: "toolu_1", name: "set_parameter", arguments: ["value": "2 m"])
        #expect(events == [
            .text("Ставлю "), .text("длину."), .call(call),
            .record([
                ["type": "thinking", "thinking": "", "signature": "abc"], ["type": "text", "text": "Ставлю длину."],
                ["type": "tool_use", "id": "toolu_1", "name": "set_parameter", "input": ["value": "2 m"]],
            ]),
        ])
    }

    /// The counts of the start (with the cache's share) and the final output count, once, when the turn has ended.
    @Test func readsUsage() async throws {
        let seen = UsageBox()
        _ = try await collect([
            #"{"type":"message_start","message":{"id":"m","usage":{"input_tokens":12,"cache_creation_input_tokens":3000,"cache_read_input_tokens":40,"output_tokens":1}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Да."}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":57}}"#,
            #"{"type":"message_stop"}"#,
        ], onUsage: { seen.add($0) })
        #expect(seen.all == [ClaudeUsage(input: 12, cacheWrite: 3000, cacheRead: 40, output: 57)])
    }

    @Test func refusalRunsNoTools() async throws {
        await #expect(throws: ClaudeProvider.Failure.refused(category: "cyber")) {
            _ = try await collect([
                #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"set_parameter","input":{}}}"#,
                #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"value\":"}}"#,
                #"{"type":"message_delta","delta":{"stop_reason":"refusal","stop_details":{"type":"refusal","category":"cyber"}}}"#,
                #"{"type":"message_stop"}"#,
            ])
        }
    }

    @Test func invalidJSONGoesBackAsError() async throws {
        let events = try await collect([
            #"{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t","name":"set_parameter","input":{}}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"value\": 2 m}"}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#,
            #"{"type":"message_stop"}"#,
        ])
        #expect(events.first == .call(ToolCall(id: "t", name: "set_parameter", arguments: ["INVALID_JSON": "{\"value\": 2 m}"])))
    }

    /// The events a stream of SSE data lines gives, with the event lines and blank lines a real stream has.
    private func collect(_ data: [String], onUsage: (@Sendable (ClaudeUsage) -> Void)? = nil) async throws -> [AssistantEvent] {
        let lines = AsyncStream<String> { continuation in
            for line in data {
                continuation.yield("event: x")
                continuation.yield("data: " + line)
                continuation.yield("")
            }
            continuation.finish()
        }
        var events: [AssistantEvent] = []
        for try await event in ClaudeProvider.events(lines, onUsage: onUsage) { events.append(event) }
        return events
    }
}

/// Counts what a provider reports from any thread.
final class UsageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [ClaudeUsage] = []
    func add(_ usage: ClaudeUsage) { lock.withLock { seen.append(usage) } }
    var all: [ClaudeUsage] { lock.withLock { seen } }
}

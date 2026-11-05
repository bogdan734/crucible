import Foundation
import Testing

@testable import CrucibleAssistant

@Suite struct OllamaProviderTests {
    private let set = ToolSpec(
        name: "set_parameter", description: "Set one parameter.",
        parameters: ["type": "object", "properties": ["value": ["type": "string"]], "required": ["value"]])

    @Test func requestBodyMatchesAPI() throws {
        let call = ToolCall(id: "call_1", name: "set_parameter", arguments: ["value": "1 m"])
        let conversation = Conversation(system: "S", messages: [
            ChatMessage(role: .user, text: "hi"),
            ChatMessage(role: .assistant, text: "", calls: [call], record: [["type": "text", "text": "claude's own record"]]),
            ChatMessage(role: .tool, text: "{\"value\":\"1 m\"}", callID: "call_1"),
            ChatMessage(role: .system, text: "tree"),
            ChatMessage(role: .assistant, text: "ok"),
            ChatMessage(role: .user, text: "next"),
        ])
        let body = OllamaProvider(model: "qwen2.5:latest").body(conversation, tools: [set])
        #expect(body["model"] == "qwen2.5:latest" && body["stream"] == true && body["think"] == false)
        #expect(body["options"]?["temperature"] == 0 && body["options"]?["num_ctx"] == 12288)
        #expect(body["tools"] == [["type": "function", "function": ["name": "set_parameter", "description": "Set one parameter.", "parameters": set.parameters]]])
        #expect(body["messages"] == [
            ["role": "system", "content": "S"],
            ["role": "user", "content": "hi"],
            ["role": "assistant", "content": "", "tool_calls": [["id": "call_1", "function": ["name": "set_parameter", "arguments": ["value": "1 m"]]]]],
            ["role": "tool", "content": "{\"value\":\"1 m\"}", "tool_name": "set_parameter"],
            ["role": "system", "content": "tree"],
            ["role": "assistant", "content": "ok"],
            ["role": "user", "content": "next"],
        ])
    }

    /// For a template that knows no tools: no `tools` field, the tools under the app's system prompt, calls written
    /// into the assistant's words, results and notes as user messages, the window at the 4096 tokens the model knows.
    @Test func hermesBodyCarriesToolsAsText() throws {
        let call = ToolCall(id: "call_1", name: "set_parameter", arguments: ["value": "1 m"])
        let conversation = Conversation(system: "S", messages: [
            ChatMessage(role: .user, text: "hi"),
            ChatMessage(role: .assistant, text: "Ставлю.", calls: [call]),
            ChatMessage(role: .tool, text: "{\"value\":\"1 m\"}", callID: "call_1"),
            ChatMessage(role: .system, text: "tree"),
            ChatMessage(role: .assistant, text: "ok"),
        ])
        let body = OllamaProvider(model: "local-8b", style: .hermes).body(conversation, tools: [set])
        #expect(body["tools"] == nil && body["options"]?["num_ctx"] == 4096 && body["options"]?["num_predict"] == 512)
        guard case .array(let messages)? = body["messages"] else {
            Issue.record("no messages in \(body)")
            return
        }
        #expect(messages.count == 6)
        #expect(messages[0]["role"] == "system" && messages[0]["content"]?.string?.hasPrefix("S\n\n# Tools\n") == true)
        #expect(messages[2] == ["role": "assistant", "content": "Ставлю.\n<tool_call>{\"name\":\"set_parameter\",\"arguments\":{\"value\":\"1 m\"}}</tool_call>"])
        #expect(messages[3] == ["role": "user", "content": "<tool_result name=\"set_parameter\" ok=\"true\">\n{\"value\":\"1 m\"}\n</tool_result>"])
        #expect(messages[4] == ["role": "user", "content": "tree"])
    }

    @Test func hermesStreamIsReadAtTheEnd() async throws {
        let events = try await collect(style: .hermes, [
            #"{"message":{"role":"assistant","content":" Ставлю "},"done":false}"#,
            #"{"message":{"role":"assistant","content":"длину.\n<tool_call>{\"name\":\"set_parameter\","},"done":false}"#,
            #"{"message":{"role":"assistant","content":"\"arguments\":{\"value\":\"4.5 m\"}}</tool_call>"},"done":false}"#,
            #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}"#,
        ])
        guard events.count == 2, case .text("Ставлю длину.") = events[0], case .call(let call) = events[1] else {
            Issue.record("events \(events)")
            return
        }
        #expect(call.name == "set_parameter" && call.arguments == ["value": "4.5 m"])
        await #expect(throws: OllamaProvider.Failure.cutOff) {
            _ = try await collect(style: .hermes, [
                #"{"message":{"role":"assistant","content":"<tool_call>{\"name\":\"set_par"},"done":false}"#,
                #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"length"}"#,
            ])
        }
    }

    /// The lines Ollama 0.40 sent for a tool call on 05.11.2026, and a word before it.
    @Test func parsesStreamedToolCall() async throws {
        let events = try await collect([
            #"{"model":"m","message":{"role":"assistant","content":"Ставлю "},"done":false}"#,
            #"{"model":"m","message":{"role":"assistant","content":"длину."},"done":false}"#,
            #"{"model":"m","message":{"role":"assistant","content":"","tool_calls":[{"id":"call_qimnurpd","function":{"index":0,"name":"set_parameter","arguments":{"value":"4.5 m","component":"block"}}}]},"done":false}"#,
            #"{"model":"m","message":{"role":"assistant","content":""},"done":true,"done_reason":"stop","eval_count":37}"#,
        ])
        #expect(events == [
            .text("Ставлю "), .text("длину."),
            .call(ToolCall(id: "call_qimnurpd", name: "set_parameter", arguments: ["value": "4.5 m", "component": "block"])),
        ])
    }

    @Test func callWithoutIDGetsOne() async throws {
        let events = try await collect([
            #"{"message":{"role":"assistant","content":"","tool_calls":[{"function":{"name":"undo","arguments":{}}}]},"done":false}"#,
            #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"stop"}"#,
        ])
        guard case .call(let call)? = events.first else {
            Issue.record("no call in \(events)")
            return
        }
        #expect(call.name == "undo" && call.id.hasPrefix("ollama_") && call.id.count > 7 && call.arguments == [:])
    }

    @Test func brokenStreamsFail() async throws {
        await #expect(throws: OllamaProvider.Failure.stream("model 'x' not found")) {
            _ = try await collect([#"{"error":"model 'x' not found"}"#])
        }
        await #expect(throws: OllamaProvider.Failure.stream("the answer stopped before its end")) {
            _ = try await collect([#"{"message":{"role":"assistant","content":"Ста"},"done":false}"#])
        }
        await #expect(throws: OllamaProvider.Failure.cutOff) {
            _ = try await collect([
                #"{"message":{"role":"assistant","content":"","tool_calls":[{"function":{"name":"undo","arguments":{}}}]},"done":false}"#,
                #"{"message":{"role":"assistant","content":""},"done":true,"done_reason":"length"}"#,
            ])
        }
    }

    private func collect(style: OllamaProvider.ToolStyle = .native, _ lines: [String]) async throws -> [AssistantEvent] {
        let stream = AsyncStream<String> { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        }
        var events: [AssistantEvent] = []
        for try await event in OllamaProvider.events(stream, style: style) { events.append(event) }
        return events
    }
}

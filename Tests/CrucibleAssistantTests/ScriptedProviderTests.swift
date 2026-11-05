import Foundation
import Testing

@testable import CrucibleAssistant

@Suite struct ScriptedProviderTests {
    @Test func repliesTurnByTurn() async throws {
        let call = ToolCall(id: "c1", name: "find_parameters", arguments: ["query": "speed"])
        let provider = ScriptedProvider(turns: [[.call(call)], [.text("Done.")]])
        var conversation = Conversation(system: "", messages: [ChatMessage(role: .user, text: "speed?")])
        var first: [AssistantEvent] = []
        for try await event in provider.respond(conversation, tools: []) { first.append(event) }
        #expect(first == [.call(call)])
        conversation.messages.append(ChatMessage(role: .assistant, text: "", calls: [call]))
        conversation.messages.append(ChatMessage(role: .tool, text: "{}", callID: "c1"))
        var second: [AssistantEvent] = []
        for try await event in provider.respond(conversation, tools: []) { second.append(event) }
        #expect(second == [.text("Done.")])
        conversation.messages.append(ChatMessage(role: .assistant, text: "Done."))
        await #expect(throws: ScriptedProvider.Exhausted.self) {
            for try await _ in provider.respond(conversation, tools: []) {}
        }
    }

    @Test func jsonValueRoundTrips() throws {
        let value: JSONValue = ["name": "wing", "chord": 1.5, "count": 3, "tags": [true, nil], "nested": ["k": "v"]]
        let data = try JSONEncoder().encode(value)
        #expect(try JSONDecoder().decode(JSONValue.self, from: data) == value)
        #expect(value["chord"]?.number == 1.5 && value["name"]?.string == "wing" && value["count"]?.number == 3)
        #expect(value["missing"] == nil && value["name"]?.number == nil)
    }
}

import Foundation
import Testing

@testable import CrucibleAssistant

/// The provider against a real server that speaks the protocol: Ollama's `/v1` on this Mac, free and without a key. Skipped where Ollama
/// is not running with a model that calls tools natively: `CRUCIBLE_TEST_OLLAMA_MODEL`, else the first installed of a few small ones
/// (`ollama pull llama3.2:3b`; a coder model writes its call as text and does not count).
private let ollamaModel: String? = {
    let candidates = ProcessInfo.processInfo.environment["CRUCIBLE_TEST_OLLAMA_MODEL"].map { [$0] } ?? ["llama3.2:3b", "qwen2.5:3b", "qwen3:4b", "qwen2.5:7b", "llama3.1:8b"]
    guard let data = try? Data(contentsOf: URL(string: "http://127.0.0.1:11434/api/tags")!),
        case .array(let models)? = (try? JSONDecoder().decode(JSONValue.self, from: data))?["models"]
    else { return nil }
    let installed = Set(models.compactMap { $0["name"]?.string })
    return candidates.first { installed.contains($0) }
}()

@Suite(.serialized, .enabled(if: ollamaModel != nil, "Ollama is not running with a model that takes tools")) struct OpenAICompatibleLiveTests {
    private let set = ToolSpec(
        name: "set_parameter", description: "Set the length of the part, in the units the person gives.",
        parameters: ["type": "object", "properties": ["value": ["type": "string", "description": "the new length with its unit"]], "required": ["value"]])

    private func provider() -> OpenAICompatibleProvider {
        OpenAICompatibleProvider(name: "ollama-v1", base: URL(string: "http://127.0.0.1:11434/v1")!, model: ollamaModel ?? "")
    }

    @Test func aRealModelAnswersInWordsAndInAToolCallOverTheOpenAIProtocol() async throws {
        let ask = Conversation(system: "You set parameters with the tool set_parameter. Call it; do not answer in words.", messages: [
            ChatMessage(role: .user, text: "Make the length 2 m.")
        ])
        var calls: [ToolCall] = []
        for try await event in provider().respond(ask, tools: [set]) { if case .call(let call) = event { calls.append(call) } }
        let call = try #require(calls.first, "the model made no call")
        #expect(call.name == "set_parameter" && call.arguments["value"]?.string?.contains("2") == true, "\(call)")
        // The result goes back as a tool message and the model answers in words, as it does with any provider.
        var talk = ask
        talk.messages += [ChatMessage(role: .assistant, text: "", calls: [call]), ChatMessage(role: .tool, text: "{\"ok\": true}", callID: call.id)]
        var words = ""
        for try await event in provider().respond(talk, tools: [set]) { if case .text(let piece) = event { words += piece } }
        #expect(!words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @Test func aModelThatIsNotThereIsRefusedWithWhatTheServerSays() async {
        let missing = OpenAICompatibleProvider(name: "ollama-v1", base: URL(string: "http://127.0.0.1:11434/v1")!, model: "no-such-model:1b")
        let ask = Conversation(system: "S", messages: [ChatMessage(role: .user, text: "hi")])
        do {
            for try await _ in missing.respond(ask, tools: []) {}
            Issue.record("a model that does not exist answered")
        } catch let OpenAICompatibleProvider.Failure.http(status, message) {
            #expect(status == 404 && message.contains("no-such-model"), "\(status) \(message)")
        } catch {
            Issue.record("\(error)")
        }
    }
}

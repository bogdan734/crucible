/// What a model sends during one assistant turn, in order. The stream ends with the turn.
public enum AssistantEvent: Sendable, Equatable {
    case text(String)
    case call(ToolCall)
    /// The provider's own record of the whole turn, to keep with it (`ChatMessage.record`).
    case record(JSONValue)
}

/// A language model behind the chat: Apple's on the device, Claude over the API, or a script for tests.
public protocol LLMProvider: Sendable {
    var name: String { get }
    func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error>
}

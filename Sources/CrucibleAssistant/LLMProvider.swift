/// What a model sends during one assistant turn, in order. The stream ends with the turn.
public enum AssistantEvent: Sendable, Equatable {
    case text(String)
    case call(ToolCall)
}

/// A language model behind the chat: Apple's on the device, Claude over the API, or a script for tests.
public protocol LLMProvider: Sendable {
    var name: String { get }
    func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error>
}

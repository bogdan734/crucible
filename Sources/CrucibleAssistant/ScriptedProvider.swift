/// Plays back fixed turns: the n-th assistant turn of a conversation gets the n-th list of events.
public struct ScriptedProvider: LLMProvider {
    public struct Exhausted: Error, Equatable {}

    public let name = "scripted"
    private let turns: [[AssistantEvent]]

    public init(turns: [[AssistantEvent]]) { self.turns = turns }

    public func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
        let turn = conversation.messages.count { $0.role == .assistant }
        return AsyncThrowingStream { continuation in
            guard turn < turns.count else {
                continuation.finish(throwing: Exhausted())
                return
            }
            for event in turns[turn] { continuation.yield(event) }
            continuation.finish()
        }
    }
}

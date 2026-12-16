/// Plays back fixed turns: the n-th assistant turn of a conversation gets the n-th list of events.
public struct ScriptedProvider: LLMProvider {
    public struct Exhausted: Error, Equatable {}

    public let name = "scripted"
    /// A script does not look at pictures; one that plays a case with a drawing in it says it does, so that the case is let through.
    public let seesImages: Bool
    private let turns: [[AssistantEvent]]

    public init(turns: [[AssistantEvent]], seesImages: Bool = false) {
        self.turns = turns
        self.seesImages = seesImages
    }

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

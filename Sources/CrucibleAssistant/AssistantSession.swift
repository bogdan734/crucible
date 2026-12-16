import CrucibleCore
import Foundation
import Observation

/// One change the assistant made, as the chat shows it, with a button to take it back.
public struct EditChip: Identifiable, Sendable, Equatable {
    public var id: UUID { edit.id }
    public let edit: Edit
    /// How many messages the conversation had when the change was made: the chat shows it after them.
    public let at: Int
    public var undone = false
}

/// A chat with one project: the person writes, the model answers and calls tools, the tools change the model.
@MainActor @Observable
public final class AssistantSession {
    /// Tool rounds per message that a chat allows: making a model takes a build, a look and a few corrections.
    public static let defaultRounds = 24

    public private(set) var conversation: Conversation
    public private(set) var chips: [EditChip] = []
    public private(set) var busy = false
    /// What the chat shows besides the conversation, such as why the assistant stopped.
    public private(set) var notice: String?
    /// What the tool under way says it is doing, such as which part it builds; nil between calls.
    public private(set) var progress: String?
    public var provider: any LLMProvider
    public let tools: ToolBox
    /// Tool rounds per message at most; a model that keeps calling tools is stopped there.
    public let maxRounds: Int
    /// The project tree the model last saw.
    private var shownTree: String

    public init(provider: any LLMProvider, tools: ToolBox, maxRounds: Int = AssistantSession.defaultRounds) {
        self.provider = provider
        self.tools = tools
        self.maxRounds = maxRounds
        conversation = Conversation(system: Prompt.system(for: tools.store, cad: tools.cad != nil))
        shownTree = Prompt.tree(of: tools.store)
        tools.onProgress = { [weak self] line in self?.progress = line }
    }

    public enum Failure: Error, Equatable {
        /// A picture was given to a model that cannot look at one; nothing was sent.
        case noVision(provider: String)
    }

    /// Sends the person's message, with the pictures that go with it, and goes on until the model answers without calling a tool. All
    /// changes of this message share one turn, which the store keeps as their origin.
    public func send(_ text: String, images: [ChatImage] = []) async throws {
        guard provider.seesImages || (images.isEmpty && !conversation.hasImages) else { throw Failure.noVision(provider: provider.name) }
        busy = true
        notice = nil
        defer { busy = false }
        let turn = UUID()
        conversation.messages.append(ChatMessage(role: .user, text: text, images: images))
        for _ in 0..<maxRounds {
            // A changed project goes in as a note, never into the system prompt: Claude's thinking blocks are bound
            // to the exact history before them, so the conversation is only ever appended to.
            let tree = Prompt.tree(of: tools.store)
            let noted = tree != shownTree
            if noted { conversation.messages.append(ChatMessage(role: .system, text: tree)) }
            var reply = ChatMessage(role: .assistant, text: "")
            do {
                for try await event in provider.respond(conversation, tools: tools.specs) {
                    switch event {
                    case .text(let words): reply.text += words
                    case .call(let call): reply.calls.append(call)
                    case .record(let record): reply.record = record
                    }
                }
            } catch {
                // A note may only stand last or before an assistant turn; one that got no answer goes.
                if noted { conversation.messages.removeLast() }
                throw error
            }
            shownTree = tree
            conversation.messages.append(reply)
            guard !reply.calls.isEmpty else { return }
            for call in reply.calls {
                let outcome = await tools.call(call, turn: turn)
                progress = nil
                conversation.messages.append(ChatMessage(role: .tool, text: Self.json(outcome.result), callID: call.id))
                chips += outcome.edits.map { EditChip(edit: $0, at: conversation.messages.count) }
            }
        }
        notice = "Остановился: \(maxRounds) шагов с инструментами подряд."
    }

    /// Takes back the chip's change for the person; the assistant's own `undo` skips it afterwards.
    public func undo(_ chip: EditChip) throws {
        guard let index = chips.firstIndex(where: { $0.id == chip.id }), !chips[index].undone else { return }
        try tools.revert(chip.edit)
        chips[index].undone = true
    }

    private static func json(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

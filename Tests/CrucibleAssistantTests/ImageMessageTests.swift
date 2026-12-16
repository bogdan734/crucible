import CrucibleCore
import CrucibleGeometry
import CrucibleFlow
import Foundation
import Testing

@testable import CrucibleAssistant

/// A message with pictures: how Claude is sent them, who may look at them, and who is kept from them.
@MainActor @Suite struct ImageMessageTests {
    private let drawing = ChatImage(mediaType: "image/png", data: Data([1, 2, 3]))

    /// A model with or without eyes that answers with its name.
    private struct Model: LLMProvider {
        let name: String
        let seesImages: Bool
        func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(.text(name))
                continuation.finish()
            }
        }
    }

    @Test func claudeIsSentThePicturesBeforeTheWordsOfTheirMessageEachWithItsOwnKind() {
        let photo = ChatImage(mediaType: "image/jpeg", data: Data([4, 5]))
        let conversation = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "Build it", images: [drawing, photo])])
        let sheet: JSONValue = ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": "AQID"]]
        let jpeg: JSONValue = ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": "BAU="]]
        #expect(ClaudeProvider.messages(conversation) == [["role": "user", "content": [sheet, jpeg, ["type": "text", "text": "Build it"]]]])
    }

    @Test func aMessageWithoutPicturesIsSentAsItWas() {
        let conversation = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "Build it")])
        #expect(ClaudeProvider.messages(conversation) == [["role": "user", "content": [["type": "text", "text": "Build it"]]]])
    }

    @Test func onlyClaudeAndAnyLadderWithAClaudeLookAtPictures() {
        #expect(ClaudeProvider(key: "k").seesImages)
        #expect(!OllamaProvider(model: "m").seesImages && !LocalProvider(userID: "u").seesImages && !ScriptedProvider(turns: []).seesImages)
        let ladder = RoutedProvider(tiers: [Tier(name: "a", provider: Model(name: "a", seesImages: false), rank: 0)]) { _ in .build }
        #expect(!ladder.seesImages)
        let sighted = RoutedProvider(
            tiers: [Tier(name: "a", provider: Model(name: "a", seesImages: false), rank: 0), Tier(name: "b", provider: Model(name: "b", seesImages: true), rank: 1)]
        ) { _ in .build }
        #expect(sighted.seesImages)
    }

    private func session(_ provider: any LLMProvider) -> AssistantSession {
        let store = ProjectStore(registry: ShapeKinds.registry)
        return AssistantSession(provider: provider, tools: ToolBox(store: store, presets: [], library: nil, runner: nil))
    }

    @Test func aModelThatCannotSeeIsRefusedAPictureBeforeAnythingIsSent() async {
        let session = session(Model(name: "blind", seesImages: false))
        await #expect(throws: AssistantSession.Failure.noVision(provider: "blind")) { try await session.send("Build it", images: [drawing]) }
        #expect(session.conversation.messages.isEmpty && !session.busy)
    }

    @Test func aConversationThatHasAPictureIsNotGivenToAModelThatCannotSeeEvenForWordsOnly() async throws {
        let session = session(Model(name: "eyes", seesImages: true))
        try await session.send("Build it", images: [drawing])
        session.provider = Model(name: "blind", seesImages: false)
        await #expect(throws: AssistantSession.Failure.noVision(provider: "blind")) { try await session.send("And a hole") }
        #expect(session.conversation.messages.count == 2, "the picture and the answer to it, nothing more")
        session.provider = Model(name: "eyes", seesImages: true)
        try await session.send("And a hole")
        #expect(session.conversation.messages.count == 4)
    }

    private func answer(_ provider: RoutedProvider, _ conversation: Conversation) async throws -> String {
        var text = ""
        for try await event in provider.respond(conversation, tools: []) { if case .text(let words) = event { text += words } }
        return text
    }

    @Test func theLadderKeepsAPictureAwayFromTheTierThatCannotSee() async throws {
        let ladder = RoutedProvider(
            tiers: [
                Tier(name: "local", provider: Model(name: "local", seesImages: false), rank: 0, starts: [.edit1], strict: true),
                Tier(name: "haiku", provider: Model(name: "haiku", seesImages: true), rank: 1), Tier(name: "opus", provider: Model(name: "opus", seesImages: true), rank: 2),
            ]
        ) { _ in .edit1 }
        let words = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "Set a length")])
        #expect(try await answer(ladder, words) == "local", "a one-number edit starts on the local model")
        let picture = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "Set a length", images: [drawing])])
        #expect(try await answer(ladder, picture) == "haiku")
        // Once a picture is in the history the local model is left out of the later words too.
        var later = picture
        later.messages += [ChatMessage(role: .assistant, text: "Done"), ChatMessage(role: .user, text: "Set another length")]
        #expect(try await answer(ladder, later) == "haiku")
    }
}

import Foundation
import Testing

@testable import CrucibleAssistant

/// A ladder of models, cheapest first: where a request starts, and when it climbs.
@Suite struct RoutedProviderTests {
    /// A provider that answers with its own name and the records it was handed, so that a test sees who answered and what it saw.
    private final class Spy: LLMProvider, @unchecked Sendable {
        let name: String
        private let lock = NSLock()
        private var seen: [[JSONValue?]] = []
        init(_ name: String) { self.name = name }
        var records: [[JSONValue?]] { lock.withLock { seen } }
        func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
            lock.withLock { seen.append(conversation.messages.filter { $0.role == .assistant }.map(\.record)) }
            return AsyncThrowingStream { continuation in
                continuation.yield(.text(name))
                continuation.yield(.record(["from": .string(name)]))
                continuation.finish()
            }
        }
    }

    private struct Ladder {
        let local = Spy("local"), haiku = Spy("haiku"), opus = Spy("opus")
        func routed(policy: OpusPolicy = .whenNeeded, kind: RequestKind = .build, asked: Counter? = nil) -> RoutedProvider {
            RoutedProvider(
                tiers: [
                    Tier(name: "local", provider: local, rank: 0, starts: [.edit1], strict: true), Tier(name: "haiku", provider: haiku, rank: 1),
                    Tier(name: "opus", provider: opus, rank: 2),
                ], policy: policy
            ) { _ in
                asked?.bump()
                return kind
            }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func bump() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }

    private func answer(_ provider: RoutedProvider, _ conversation: Conversation) async throws -> String {
        var text = ""
        for try await event in provider.respond(conversation, tools: []) { if case .text(let words) = event { text += words } }
        return text
    }

    private func error() -> ChatMessage { ChatMessage(role: .tool, text: "{\"error\":\"no component x\"}", callID: "1") }
    private func fine() -> ChatMessage { ChatMessage(role: .tool, text: "{\"changed\":\"x.sizeX\"}", callID: "1") }
    private func asking(_ id: String, _ name: String = "set_parameter", _ argument: JSONValue = ["value": "1 m"]) -> ChatMessage {
        ChatMessage(role: .assistant, text: "", calls: [ToolCall(id: id, name: name, arguments: argument)])
    }

    @Test func aRequestStartsAtTheCheapestTierThatTakesItsKind() async throws {
        // Setting a number is within the local model; building a part is not, and Haiku, the next up, takes it; the top tier only when
        // the policy says always, never when it says never.
        let ladder = Ladder()
        let start = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "make it 2 m long")])
        #expect(try await answer(ladder.routed(kind: .edit1), start) == "local")
        #expect(try await answer(ladder.routed(kind: .build), start) == "haiku")
        #expect(try await answer(ladder.routed(policy: .always, kind: .edit1), start) == "opus")
        // Never: on the rung below the top however hard the request, and when climbing too.
        let troubled = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), error(), asking("b"), error()])
        #expect(try await answer(ladder.routed(policy: .never, kind: .calc), troubled) == "haiku")
    }

    @Test func twoToolErrorsInARowClimbOneTier() async throws {
        let ladder = Ladder()
        let one = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), error()])
        #expect(try await answer(ladder.routed(), one) == "haiku")
        let two = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), error(), asking("b", "edit"), error()])
        #expect(try await answer(ladder.routed(), two) == "opus")
        // An error between successes does not count: they must follow each other.
        let apart = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), error(), asking("b", "edit"), fine(), asking("c", "edit2"), error()])
        #expect(try await answer(ladder.routed(), apart) == "haiku")
    }

    @Test func aCallRepeatedAsItWasClimbsOneTier() async throws {
        let ladder = Ladder()
        let repeated = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), fine(), asking("b"), fine()])
        #expect(try await answer(ladder.routed(), repeated) == "opus")
        let changed = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), fine(), asking("b", "set_parameter", ["value": "2 m"]), fine()])
        #expect(try await answer(ladder.routed(), changed) == "haiku")
    }

    @Test func theEighthRoundClimbsAndNoMoreThanTheTopIsReached() async throws {
        let ladder = Ladder()
        var rounds: [ChatMessage] = [ChatMessage(role: .user, text: "q")]
        for index in 0..<7 { rounds += [asking("c\(index)", "tool\(index)"), fine()] }
        #expect(try await answer(ladder.routed(), Conversation(system: "s", messages: rounds)) == "haiku", "seven rounds")
        rounds += [asking("c7", "tool7"), fine()]
        #expect(try await answer(ladder.routed(), Conversation(system: "s", messages: rounds)) == "opus", "eight rounds")
        var failing: [ChatMessage] = [ChatMessage(role: .user, text: "q")]
        for index in 0..<10 { failing += [asking("e\(index)", "tool\(index)"), error()] }
        #expect(try await answer(ladder.routed(), Conversation(system: "s", messages: failing)) == "opus", "ten errors stay on the top")
    }

    @Test func eachPairOfErrorsIsOneClimbNotMore() async throws {
        // On a ladder of four tiers a turn that starts on the first and meets four errors in a row is on the third: two climbs, one for
        // each pair, not one for every error after the first pair.
        let spies = (0..<4).map { Spy("tier\($0)") }
        let provider = RoutedProvider(tiers: spies.enumerated().map { Tier(name: "tier\($0.offset)", provider: $0.element, rank: $0.offset) }) { _ in .ask }
        var turn: [ChatMessage] = [ChatMessage(role: .user, text: "q")]
        for index in 0..<4 { turn += [asking("e\(index)", "tool\(index)"), error()] }
        #expect(try await answer(provider, Conversation(system: "s", messages: turn)) == "tier2")
    }

    @Test func aLocalTierThatDoesNotTrustItselfClimbsOnTheFirstError() async throws {
        // The local model is trusted on a command only until a tool error: one error, not two, takes it up.
        let ladder = Ladder()
        let slip = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "make it 2 m long"), asking("a"), error()])
        #expect(try await answer(ladder.routed(kind: .edit1), slip) == "haiku")
    }

    @Test func recordsGoBackOnlyToTheirAuthor() async throws {
        // Haiku's turn kept a record; when Haiku answers again it gets its record back unwrapped, when Opus answers it gets none.
        let ladder = Ladder()
        let wrapped: JSONValue = ["tier": "haiku", "record": ["from": "haiku"]]
        let first = ChatMessage(role: .assistant, text: "", calls: [ToolCall(id: "a", name: "t", arguments: [:])], record: wrapped)
        let history = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), first, fine()])
        _ = try await answer(ladder.routed(), history)
        #expect(ladder.haiku.records == [[["from": "haiku"]]], "\(ladder.haiku.records)")
        let troubled = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), first, error(), asking("b", "u"), error()])
        _ = try await answer(ladder.routed(), troubled)
        #expect(ladder.opus.records.last?.first == .some(nil), "Opus is given no record of Haiku's: \(ladder.opus.records)")
    }

    @Test func theAnswersOwnRecordIsKeptWithItsAuthor() async throws {
        let ladder = Ladder()
        var records: [JSONValue] = []
        for try await event in ladder.routed().respond(Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q")]), tools: []) {
            if case .record(let record) = event { records.append(record) }
        }
        #expect(records == [["tier": "haiku", "record": ["from": "haiku"]]], "\(records)")
    }

    @Test func theTiersThatAnsweredAreKeptInOrder() async throws {
        // A round on Haiku, then, after two errors, a round on Opus: the provider says who answered, for the chat to tell.
        let ladder = Ladder(), provider = ladder.routed()
        _ = try await answer(provider, Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q")]))
        _ = try await answer(provider, Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), error(), asking("b", "u"), error()]))
        #expect(provider.answers == ["haiku", "opus"], "\(provider.answers)")
    }

    @Test func theKindIsAskedOncePerMessage() async throws {
        let ladder = Ladder(), asked = Counter()
        let provider = ladder.routed(asked: asked)
        let first = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q")])
        _ = try await answer(provider, first)
        var later = first
        later.messages += [asking("a"), fine()]
        _ = try await answer(provider, later)
        #expect(asked.value == 1, "asked \(asked.value) times")
        later.messages += [ChatMessage(role: .user, text: "next")]
        _ = try await answer(provider, later)
        #expect(asked.value == 2)
    }

    @Test func theKindIsReadFromAWordAndAnythingElseIsABuild() async throws {
        for (word, kind) in [("ask", RequestKind.ask), ("edit1", .edit1), ("Build.", .build), (" calc\n", .calc), ("I think this is hard", .build), ("", .build)] {
            let classify = RequestKind.classifier(by: Spy2(word))
            #expect(try await classify("make a wing") == kind, "\(word)")
        }
    }

    /// A model that writes `sheet` as the worksheet and keeps what it was asked.
    private final class Writer: LLMProvider, @unchecked Sendable {
        let name = "writer"
        private let sheet: String
        private let lock = NSLock()
        private var asked: [(conversation: Conversation, tools: [ToolSpec])] = []
        init(_ sheet: String) { self.sheet = sheet }
        var questions: [(conversation: Conversation, tools: [ToolSpec])] { lock.withLock { asked } }
        func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
            lock.withLock { asked.append((conversation, tools)) }
            return AsyncThrowingStream { continuation in
                continuation.yield(.text(sheet))
                continuation.finish()
            }
        }
    }

    private func events(_ provider: RoutedProvider, _ conversation: Conversation) async throws -> [AssistantEvent] {
        var all: [AssistantEvent] = []
        for try await event in provider.respond(conversation, tools: [ToolSpec(name: "set", description: "d", parameters: [:])]) { all.append(event) }
        return all
    }

    @Test func aCalculationGetsItsWorksheetFirstAndTheExecutorReadsIt() async throws {
        // The sheet is written by the writer without tools, shown as the start of the answer, and handed to Haiku, who follows it, as the
        // last note of the conversation; Haiku then speaks as always.
        let ladder = Ladder(), writer = Writer("1. wing.chord = 0.2 m (0.4 m / 2)")
        let provider = RoutedProvider(tiers: [Tier(name: "haiku", provider: ladder.haiku, rank: 1), Tier(name: "opus", provider: ladder.opus, rank: 2)], sheetWriter: writer) { _ in .calc }
        let start = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "chord is half of 0.4 m")])
        let all = try await events(provider, start)
        #expect(all.first == .text("Расчётный лист:\n1. wing.chord = 0.2 m (0.4 m / 2)\n\n") && all.contains(.text("haiku")), "\(all)")
        #expect(writer.questions.count == 1 && writer.questions[0].tools.isEmpty && writer.questions[0].conversation.messages.last?.role == .system)
        #expect(writer.questions[0].conversation.messages.last?.text.contains("worksheet") == true)
    }

    @Test func theExecutorIsHandedTheSheetAsTheLastNote() async throws {
        let seen = Seen(), writer = Writer("1. a = 2 m")
        let provider = RoutedProvider(tiers: [Tier(name: "haiku", provider: seen, rank: 1), Tier(name: "opus", provider: Ladder().opus, rank: 2)], sheetWriter: writer) { _ in .calc }
        _ = try await events(provider, Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q")]))
        let last = try #require(seen.conversations.last?.messages.last)
        #expect(last.role == .system && last.text.contains("1. a = 2 m") && last.text.contains("Расчётный лист"), "\(last)")
    }

    @Test func simpleKindsGetNoWorksheetAndNeitherDoesTheTopTierOrALaterRound() async throws {
        let ladder = Ladder()
        func provider(_ kind: RequestKind, _ policy: OpusPolicy, _ writer: Writer) -> RoutedProvider {
            RoutedProvider(
                tiers: [Tier(name: "haiku", provider: ladder.haiku, rank: 1), Tier(name: "opus", provider: ladder.opus, rank: 2)], policy: policy, sheetWriter: writer
            ) { _ in kind }
        }
        let start = Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q")])
        for kind in [RequestKind.ask, .edit1, .build] {
            let writer = Writer("sheet")
            let all = try await events(provider(kind, .whenNeeded, writer), start)
            #expect(writer.questions.isEmpty && !all.contains { if case .text(let words) = $0 { words.hasPrefix("Расчётный") } else { false } }, "\(kind)")
        }
        let always = Writer("sheet"), never = Writer("sheet"), later = Writer("sheet")
        _ = try await events(provider(.calc, .always, always), start)
        _ = try await events(provider(.calc, .never, never), start)
        _ = try await events(provider(.calc, .whenNeeded, later), Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q"), asking("a"), fine()]))
        #expect(always.questions.isEmpty && never.questions.isEmpty && later.questions.isEmpty, "the top tier, no Opus, a later round: no sheet")
    }

    @Test func aSheetWithNothingInItIsNoSheet() async throws {
        let ladder = Ladder(), writer = Writer("  \n")
        let provider = RoutedProvider(tiers: [Tier(name: "haiku", provider: ladder.haiku, rank: 1), Tier(name: "opus", provider: ladder.opus, rank: 2)], sheetWriter: writer) { _ in .calc }
        let all = try await events(provider, Conversation(system: "s", messages: [ChatMessage(role: .user, text: "q")]))
        #expect(all.first == .text("haiku"), "\(all)")
    }

    /// A model that keeps the conversations it was given.
    private final class Seen: LLMProvider, @unchecked Sendable {
        let name = "seen"
        private let lock = NSLock()
        private var kept: [Conversation] = []
        var conversations: [Conversation] { lock.withLock { kept } }
        func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
            lock.withLock { kept.append(conversation) }
            return AsyncThrowingStream { continuation in
                continuation.yield(.text("seen"))
                continuation.finish()
            }
        }
    }

    private struct Spy2: LLMProvider {
        let word: String
        init(_ word: String) { self.word = word }
        let name = "classifier"
        func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(.text(word))
                continuation.finish()
            }
        }
    }
}

import Foundation

/// One rung of the ladder: a model, dearer the higher its rank, with the kinds of request it may be the first to take and whether
/// it is held to the strict standard of climbing at its first failed tool call.
public struct Tier: Sendable {
    public let name: String
    public let provider: any LLMProvider
    public let rank: Int
    public let starts: Set<RequestKind>
    public let strict: Bool

    public init(name: String, provider: any LLMProvider, rank: Int, starts: Set<RequestKind> = Set(RequestKind.allCases), strict: Bool = false) {
        (self.name, self.provider, self.rank, self.starts, self.strict) = (name, provider, rank, starts, strict)
    }
}

/// Whether the dearest tier is used.
public enum OpusPolicy: String, Sendable, CaseIterable {
    case never, whenNeeded, always
}

/// Several models behind one: each message of the person's is sorted by a cheap call into a kind, starts on the cheapest tier that may
/// take that kind, and goes up a tier at each sign of trouble (`TurnWatch`) the code sees in its turn. A model's own record of a turn
/// (Claude's thinking blocks are bound to the history before them) goes back only to the tier that wrote it. A calculation that starts
/// below the top tier gets a worksheet first from the `sheetWriter`, shown in the chat and handed to the tier that follows it.
public final class RoutedProvider: LLMProvider, @unchecked Sendable {
    public let name = "hybrid"
    public var seesImages: Bool { tiers.contains { $0.provider.seesImages } }
    /// The rungs, cheapest first.
    public let tiers: [Tier]
    public let policy: OpusPolicy
    private let sheetWriter: (any LLMProvider)?
    private let classify: @Sendable (String) async throws -> RequestKind
    private let lock = NSLock()
    private var kinds: [UUID: RequestKind] = [:]
    private var answered: [String] = []

    /// The tiers that answered the rounds so far, in order, for the chat to say who answered a message.
    public var answers: [String] { lock.withLock { answered } }

    /// `tiers` in any order, cheapest by rank first.
    public init(
        tiers: [Tier], policy: OpusPolicy = .whenNeeded, sheetWriter: (any LLMProvider)? = nil,
        classify: @escaping @Sendable (String) async throws -> RequestKind
    ) {
        self.tiers = tiers.sorted { $0.rank < $1.rank }
        self.policy = policy
        self.sheetWriter = sheetWriter
        self.classify = classify
    }

    public func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
        AsyncThrowingStream { continuation in
            let work = Task {
                do {
                    guard let asked = conversation.messages.lastIndex(where: { $0.role == .user }) else { throw Failure.noMessage }
                    let kind = try await kind(of: conversation.messages[asked])
                    let index = tier(for: kind, turn: conversation.messages[(asked + 1)...], sighted: conversation.hasImages)
                    let tier = tiers[index]
                    lock.withLock { answered.append(tier.name) }
                    var shown = history(conversation, for: tier)
                    if kind == .calc, asked == conversation.messages.count - 1, index < tiers.count - 1, policy != .never, let writer = sheetWriter {
                        let sheet = try await Worksheet.write(for: conversation, using: writer)
                        if !sheet.isEmpty {
                            continuation.yield(.text("Расчётный лист:\n\(sheet)\n\n"))
                            shown.messages.append(Worksheet.note(sheet))
                        }
                    }
                    for try await event in tier.provider.respond(shown, tools: tools) {
                        if case .record(let record) = event {
                            continuation.yield(.record(["tier": .string(tier.name), "record": record]))
                        } else {
                            continuation.yield(event)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    private enum Failure: Error { case noMessage }

    /// The kind of the person's message, asked once.
    private func kind(of message: ChatMessage) async throws -> RequestKind {
        if let known = lock.withLock({ kinds[message.id] }) { return known }
        let found = try await classify(message.text)
        lock.withLock { kinds[message.id] = found }
        return found
    }

    /// The index of the tier a round answers on: the cheapest that takes the kind (the top under `always`), a tier up for each sign of
    /// trouble in the turn so far, the top never reached under `never`. With pictures in the conversation only a tier that looks at
    /// pictures starts it.
    private func tier(for kind: RequestKind, turn: ArraySlice<ChatMessage>, sighted: Bool) -> Int {
        let top = policy == .never && tiers.count > 1 ? tiers.count - 2 : tiers.count - 1
        let start = policy == .always ? tiers.count - 1 : min(top, tiers.firstIndex { $0.starts.contains(kind) && (!sighted || $0.provider.seesImages) } ?? top)
        let climbed = TurnWatch.tiers(in: turn, start: start, strict: tiers.map(\.strict))
        return min(climbed, top)
    }

    /// The conversation as `tier` is to see it: its own records unwrapped, the other tiers' dropped.
    private func history(_ conversation: Conversation, for tier: Tier) -> Conversation {
        var shown = conversation
        shown.messages = conversation.messages.map { message in
            var shown = message
            if case .object(let wrapped)? = message.record {
                shown.record = wrapped["tier"]?.string == tier.name ? wrapped["record"] : nil
            }
            return shown
        }
        return shown
    }
}

import Foundation

/// The signs of trouble in a turn that the code itself sees, each of which takes the turn one tier up the ladder: two tool errors one
/// after the other (one, on a tier that is held to the strict standard), a call made again exactly as it was, and eight rounds of the
/// model answering.
enum TurnWatch {
    /// The rounds of the person's message (`turn` runs from the message after theirs) the signs fire in, as the tier each round is
    /// answered on: starting at `start`, one up for each sign, never past the top of `strict.count` tiers.
    static func tiers(in turn: ArraySlice<ChatMessage>, start: Int, strict: [Bool]) -> Int {
        var (tier, failures, rounds) = (start, 0, 0)
        var previous: [ToolCall] = []
        func climb() { tier = min(tier + 1, strict.count - 1) }
        for message in turn {
            switch message.role {
            case .assistant:
                rounds += 1
                if !message.calls.isEmpty, sameCalls(previous, message.calls) { climb() }
                if rounds % 8 == 0 { climb() }
                if !message.calls.isEmpty { previous = message.calls }
            case .tool:
                guard failed(message) else {
                    failures = 0
                    continue
                }
                failures += 1
                if failures >= (strict[tier] ? 1 : 2) {
                    climb()
                    failures = 0
                }
            default:
                break
            }
        }
        return tier
    }

    /// A tool's answer that says it could not go on: an object with an `error`.
    private static func failed(_ message: ChatMessage) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: Data(message.text.utf8)) as? [String: Any] else { return false }
        return object["error"] != nil
    }

    private static func sameCalls(_ first: [ToolCall], _ second: [ToolCall]) -> Bool {
        first.count == second.count && zip(first, second).allSatisfy { $0.name == $1.name && $0.arguments == $1.arguments }
    }
}

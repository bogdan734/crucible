import Foundation

/// What the requests to Claude used, summed from the API's own counts for each model, and what that costs by list price.
public final class SpendMeter: @unchecked Sendable {
    /// Dollars per million tokens: input, output, cache read. A cache write costs 1.25 times the input price. Prices of the claude-api
    /// reference of 06.10.2026, not checked against the account's bill.
    public static let prices: [String: (input: Double, output: Double, read: Double)] = [
        "claude-haiku-5-5": (0.10, 0.50, 0.01), "claude-sonnet-5-5": (2, 10, 0.20), "claude-opus-5-5": (4, 20, 0.20),
    ]

    private let lock = NSLock()
    private var used: [String: (usage: ClaudeUsage, turns: Int)] = [:]

    public init() {}

    /// Counts a turn of `model`.
    public func add(_ usage: ClaudeUsage, model: String) {
        lock.withLock {
            let before = used[model] ?? (ClaudeUsage(), 0)
            used[model] = (before.usage + usage, before.turns + 1)
        }
    }

    /// Dollars by the list price, of `model` or, when none is named, of all together; a model without a price counts nothing.
    public func dollars(model: String? = nil) -> Double {
        let all = lock.withLock { used }
        return all.filter { model == nil || $0.key == model }.reduce(0) { total, entry in
            guard let price = Self.prices[entry.key] else { return total }
            let usage = entry.value.usage
            return total + (Double(usage.input) * price.input + Double(usage.cacheWrite) * 1.25 * price.input
                + Double(usage.cacheRead) * price.read + Double(usage.output) * price.output) / 1_000_000
        }
    }

    /// The tokens and the price of one model, as a line or two for the evaluation's printout.
    public func report(model: String) -> String {
        let (usage, turns) = lock.withLock { used[model] ?? (ClaudeUsage(), 0) }
        var line = "tokens in \(turns) requests: input \(usage.input), cache write \(usage.cacheWrite), cache read \(usage.cacheRead), output \(usage.output)"
        if Self.prices[model] != nil { line += String(format: "\nabout $%.3f by list price (%@)", dollars(model: model), model) }
        return line
    }
}

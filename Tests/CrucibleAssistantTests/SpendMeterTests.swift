import Foundation
import Testing

@testable import CrucibleAssistant

/// What the requests to Claude cost by list price.
@Suite struct SpendMeterTests {
    @Test func tokensArePricedPerModelAndAddedUp() {
        // A million tokens of each kind on Haiku at 0.10 input, 0.50 output, 0.01 cache read, a cache write at 1.25 times the input:
        // 0.10 + 0.125 + 0.01 + 0.50 = 0.735 dollars; on Opus a million of input alone is 4 dollars.
        let meter = SpendMeter()
        meter.add(ClaudeUsage(input: 1_000_000, cacheWrite: 1_000_000, cacheRead: 1_000_000, output: 1_000_000), model: "claude-haiku-5-5")
        #expect(abs(meter.dollars(model: "claude-haiku-5-5") - 0.735) < 1e-12)
        meter.add(ClaudeUsage(input: 1_000_000), model: "claude-opus-5-5")
        #expect(abs(meter.dollars(model: "claude-opus-5-5") - 4) < 1e-12 && abs(meter.dollars() - 4.735) < 1e-12)
    }

    @Test func aModelWithoutAPriceCountsNothingAndTheReportSaysWhatWasUsed() {
        let meter = SpendMeter()
        meter.add(ClaudeUsage(input: 5), model: "claude-unknown")
        meter.add(ClaudeUsage(input: 1_000_000, output: 100_000), model: "claude-haiku-5-5")
        meter.add(ClaudeUsage(input: 1_000_000, output: 100_000), model: "claude-haiku-5-5")
        #expect(meter.dollars(model: "claude-unknown") == 0 && abs(meter.dollars() - 0.3) < 1e-12)
        let report = meter.report(model: "claude-haiku-5-5")
        #expect(report.contains("in 2 requests: input 2000000") && report.contains("$0.300"), "\(report)")
        #expect(!meter.report(model: "claude-unknown").contains("$"))
    }
}

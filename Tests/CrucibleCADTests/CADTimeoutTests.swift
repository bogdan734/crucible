import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A build that does not end: a boolean on a shape it cannot cope with can run for ever, and the window would wait for ever with it.
/// The engine gives each request a time, stops FreeCAD when it is past, and answers the next request with a new one.
@Suite(.serialized) struct CADTimeoutTests {
    @Test func theErrorSaysHowLongTheEngineWaitedAndWhatToDo() {
        let words = CADError.timedOut(seconds: 300).description
        #expect(words.contains("300 s") && words.contains("simpler"), "\(words)")
    }

    /// Two hundred 40-tooth gears turned about a point 30 mm from each one's axis, and joined: they lie over each other, and the
    /// step that joins them runs for minutes, far past a second.
    private let slow = CADRecipe(features: [
        .gear("g", module: 1, teeth: 40, height: 5),
        .circularArray("ring", base: "g", count: 200, axis: "z", at: [30, 0, 0]),
    ])

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed"), .timeLimit(.minutes(1)))
    func aRequestThatRunsPastTheTimeoutIsStoppedAndTheNextOneIsAnswered() async throws {
        let engine = CADEngine(timeout: 1)
        do {
            _ = try await engine.run(slow)
            Issue.record("two hundred overlapping gears were joined within a second")
        } catch CADError.timedOut(let seconds) {
            #expect(seconds == 1)
        }
        let result = try await engine.run(CADRecipe(features: [.box("b", size: [10, 10, 10])]))
        #expect(abs(result.volume - 1e-6) < 1e-14, "\(result.volume)")
        await engine.stop()
    }
}

import Foundation
import Testing

@testable import CrucibleCAD

/// How a joint slides and is oiled, as a model writes it, read before any solver sees it; no FreeCAD.
@Suite struct CADWearReaderTests {
    private func read(_ json: String) throws -> CADWear {
        try CADStudyReader.wear(from: try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:])
    }

    /// What reading `json` says is wrong with it, or nil when it reads.
    private func complaint(_ json: String) throws -> String? {
        do {
            _ = try read(json)
            return nil
        } catch let failure as CADStudyReader.Failure {
            return failure.description
        }
    }

    @Test func aWearIsReadTheWayAModelWritesIt() throws {
        let plain = try read(#"{"between": ["shaft", "bush"], "slidePerCycleMm": 10, "cycles": 1e6, "lubrication": "good"}"#)
        #expect(plain.between == ["shaft", "bush"] && abs(plain.slide - 0.01) < 1e-15 && plain.cycles == 1e6 && plain.lubrication == .good)
        #expect(plain.pairing == nil && plain.allowable == nil)
        let full = try read(#"{"between": ["a", "b"], "slidePerCycleMm": 2, "cycles": 5, "lubrication": "dry", "pairing": "partly", "allowableMm": 0.2}"#)
        #expect(full.pairing == .partly && abs((full.allowable ?? 0) - 0.2e-3) < 1e-15 && full.lubrication == .dry)
    }

    @Test func aWearThatCannotBeUsedIsNamed() throws {
        let base = #""between": ["a", "b"], "slidePerCycleMm": 2, "cycles": 5"#
        #expect(try complaint("{\(base)}")?.hasPrefix("lubrication is required: dry, poor, good or excellent") == true)
        #expect(try complaint(#"{\#(base), "lubrication": "oily"}"#)?.hasPrefix("lubrication must be dry, poor, good or excellent") == true)
        #expect(try complaint(#"{\#(base), "lubrication": "good", "pairing": "friends"}"#)?.hasPrefix("pairing must be identical, compatible, partly or incompatible") == true)
        #expect(try complaint(#"{"between": "a", "slidePerCycleMm": 2, "cycles": 5, "lubrication": "good"}"#)?.hasPrefix("between must name two parts") == true)
        #expect(try complaint(#"{"between": ["a", "b"], "cycles": 5, "lubrication": "good"}"#)?.hasPrefix("slidePerCycleMm is required") == true)
        #expect(try complaint(#"{\#(base), "lubrication": "good", "allowableMm": "deep"}"#)?.hasPrefix("allowableMm must be a number") == true)
    }
}

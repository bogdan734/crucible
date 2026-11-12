import Foundation
import Testing

@testable import CrucibleCAD

/// How the loads of a study come and go, as a model writes it, read and checked before any solver sees it; no FreeCAD.
@Suite struct CADCycleReaderTests {
    private func read(_ json: String) throws -> CADCycle {
        try CADStudyReader.cycle(from: try JSONSerialization.jsonObject(with: Data(json.utf8)))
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

    @Test func aCycleIsReadTheWayAModelWritesIt() throws {
        #expect(try read(#"{"ratio": -1}"#) == CADCycle(ratio: -1))
        let full = try read(#"{"ratio": 0, "cycles": 2e6, "finish": "hot-rolled", "reliability": 99, "loading": "bending", "residualMPa": -200}"#)
        #expect(full == CADCycle(ratio: 0, cycles: 2e6, finish: .hotRolled, reliability: 99, loading: .bending, residual: -200e6))
        #expect(try read(#"{"ratio": 0.5, "roughnessRz": 6.3}"#).roughness == 6.3)
    }

    @Test func aCycleThatCannotBeUsedIsNamed() throws {
        #expect(try complaint(#"{"cycles": 1e6}"#)?.hasPrefix("cycle.ratio is required") == true)
        #expect(try complaint(#"{"ratio": "reversed"}"#)?.hasPrefix("cycle.ratio must be a number") == true)
        #expect(try complaint(#"{"ratio": 1}"#)?.hasPrefix("cycle: ratio must be below 1") == true)
        #expect(try complaint(#"{"ratio": -1, "finish": "polished"}"#) == "cycle.finish must be one of ground, machined, hot-rolled, as-forged")
        #expect(try complaint(#"{"ratio": -1, "finish": "ground", "roughnessRz": 2}"#) == "cycle takes finish or roughnessRz, not both")
        #expect(try complaint(#"{"ratio": -1, "loading": "torsion"}"#) == "cycle.loading must be axial or bending")
        #expect(try complaint(#"{"ratio": -1, "reliability": 80}"#)?.contains("50, 90, 95, 99 or 99.9") == true)
        #expect(try complaint(#"{"ratio": -1, "R": 0}"#)?.hasPrefix("cycle.R is no member of a cycle; the members are ratio, cycles") == true)
        #expect(try complaint(#"[-1]"#) == #"cycle must be an object like {"ratio": -1}"#)
    }

    @Test func aSteadyLoadIsReadAndGoesWithACycle() throws {
        let json = #"""
            {"material": "steel", "supports": [{"face": "left"}], "loads": [{"region": {"face": "right"}, "force": [100, 0, 0], "steady": true},
            {"region": {"face": "right"}, "force": [0, 0, -50]}]}
            """#
        let study = try CADStudyReader.study(from: try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]))
        #expect(study.loads.map(\.steady) == [true, false])
        #expect(throws: CADStudyReader.Failure(description: "loads[0].steady goes with cycle: a steady load stays while the others come and go, and no cycle is given")) {
            try CADStudyReader.steadyNeedsCycle(study.loads)
        }
        #expect(throws: Never.self) { try CADStudyReader.steadyNeedsCycle([study.loads[1]]) }
        let flag = #"{"material": "steel", "supports": [{"face": "left"}], "loads": [{"region": {"face": "right"}, "force": [1, 0, 0], "steady": "yes"}]}"#
        #expect(throws: CADStudyReader.Failure(description: "loads[0].steady must be true or false")) {
            try CADStudyReader.study(from: try #require(JSONSerialization.jsonObject(with: Data(flag.utf8)) as? [String: Any]))
        }
    }
}

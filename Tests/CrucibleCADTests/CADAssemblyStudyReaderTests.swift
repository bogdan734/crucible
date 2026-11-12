import Foundation
import Testing

@testable import CrucibleCAD

/// A strength study of an assembly as a model writes it, each support and load naming its part; no FreeCAD.
@Suite struct CADAssemblyStudyReaderTests {
    private let parts = ["lower", "upper"]
    private let steel = CADMaterials.named("steel")

    private func read(_ json: String, own: [String: CADMaterial]? = nil) throws -> CADAssemblyStudy {
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        return try CADStudyReader.assemblyStudy(from: object, parts: parts, own: own ?? ["lower": try #require(steel), "upper": try #require(CADMaterials.named("aluminium"))])
    }

    /// What reading `json` says is wrong with it, or nil when it reads.
    private func complaint(_ json: String, own: [String: CADMaterial]? = nil) throws -> String? {
        do {
            _ = try read(json, own: own)
            return nil
        } catch let failure as CADStudyReader.Failure {
            return failure.description
        }
    }

    private let held = #""supports": [{"part": "lower", "face": "bottom"}]"#
    private let pressed = #""loads": [{"region": {"part": "upper", "face": "top"}, "force": [0, 0, -500]}]"#

    @Test func eachSupportAndLoadNamesItsPartAndEachPartKeepsItsMaterial() throws {
        let study = try read(#"{\#(held), \#(pressed), "meshSize": 2}"#)
        #expect(study.supports == [CADPartRegion(part: "lower", region: CADRegion(face: "bottom"))])
        #expect(study.loads == [CADPartLoad(part: "upper", load: CADLoad(region: CADRegion(face: "top"), force: [0, 0, -500]))])
        #expect(study.materials["lower"]?.name == "steel" && study.materials["upper"]?.name == "aluminium" && study.meshSize == 2)
        // A part without a material takes the one the call names.
        let named = try read(#"{"material": "titanium", \#(held), \#(pressed)}"#, own: ["lower": try #require(steel)])
        #expect(named.materials["lower"]?.name == "steel" && named.materials["upper"]?.name == "titanium")
        #expect(try read(#"{\#(held), "gravity": true}"#).loads.isEmpty, "the weight may be the only load")
    }

    @Test func aMistakeIsToldWhereItIs() throws {
        #expect(try complaint(#"{\#(held), \#(pressed)}"#, own: ["lower": try #require(steel)]) == "part upper has no material: give it one, or name a material here for the parts that have none")
        #expect(try complaint(#"{"supports": [{"part": "middle", "face": "bottom"}], \#(pressed)}"#) == "supports[0].part must name a part of the assembly: one of lower, upper")
        #expect(try complaint(#"{"supports": [{"face": "bottom"}], \#(pressed)}"#)?.hasPrefix("supports[0].part must name a part") == true)
        #expect(try complaint(#"{\#(held), "loads": [{"region": {"face": "top"}, "force": [0, 0, -1]}]}"#)?.hasPrefix("loads[0].region.part must name a part") == true)
        #expect(try complaint(#"{\#(held), "loads": [{"region": {"part": "upper", "face": "up"}, "force": [0, 0, -1]}]}"#)?.hasPrefix("loads[0].region") == true)
        #expect(try complaint(#"{\#(held), \#(pressed), "plastic": true}"#)?.hasPrefix("plastic is no member of a study of an assembly") == true)
        #expect(try complaint(#"{\#(held)}"#)?.contains("loads is required") == true)
        let steady = #""loads": [{"region": {"part": "upper", "face": "top"}, "force": [0, 0, -500], "steady": true}]"#
        #expect(try complaint(#"{\#(held), \#(steady)}"#)?.hasPrefix("loads[0].steady goes with cycle") == true, "an assembly takes no cycle")
    }
}

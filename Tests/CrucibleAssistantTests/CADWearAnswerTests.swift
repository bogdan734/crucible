import Foundation
import Testing

@testable import CrucibleAssistant
@testable import CrucibleCAD

/// The answer of `cad_wear` in numbers and words; no FreeCAD.
@MainActor @Suite struct CADWearAnswerTests {
    private func answer(cycles: Double, allowable: Double?, notes: JSONValue? = nil) throws -> JSONValue {
        guard let steel = CADMaterials.named("steel"), let aluminium = CADMaterials.named("aluminium") else { preconditionFailure("no metals") }
        let wear = CADWear(between: ["shaft", "bush"], slide: 10e-3, cycles: cycles, lubrication: .good, allowable: allowable)
        let worn = try #require(wear.worn(force: 1000...1000, area: 100e-6, materials: ["shaft": steel, "bush": aluminium]))
        return ToolBox.wearAnswer(worn, wear: wear, material: "aluminium", notes: notes)
    }

    @Test func eachNoteOfTheMaterialsIsSaidOnce() {
        // Two parts of one card say its notes once; the table's materials say none.
        let odd = CADMaterial(name: "Сплав", youngs: 70e9, poisson: 0.33, density: 2.7, yieldStrength: 250e6, notes: ["a slipped unit?", "an endurance too high"])
        #expect(ToolBox.notes(of: [odd, CADMaterials.all[0], odd]) == ["a slipped unit?", "an endurance too high"])
        #expect(ToolBox.notes(of: CADMaterials.all) == nil)
    }

    @Test func whatTheMaterialsSayIsSaidWithTheWear() throws {
        let said: JSONValue = ["material Сплав: a slipped unit?"]
        #expect(try answer(cycles: 1e6, allowable: nil, notes: said)["materialNotes"] == said)
        #expect(try answer(cycles: 1e6, allowable: nil)["materialNotes"] == nil)
    }

    @Test func aJointIsAnsweredInMicrometresCubicMillimetresAndCycles() throws {
        // 1000 N on 100 mm² of aluminium under steel, oiled well, 10 km: 107.3 mm³ and 1.073 mm, from a third to three times.
        let found = try answer(cycles: 1e6, allowable: 0.1e-3)
        #expect(
            found["verdict"]?.string
                == "bush, of aluminium, the softer, wears 0.358 to 3.22 mm deep in the 1e+06 cycles; it wears past the 0.1 mm allowed before them, in 3.11e+04 to 2.79e+05 cycles")
        #expect(found["depthUm"] == [357.8, 3220] && found["wornMm3"] == [35.78, 322] && found["cyclesToAllowable"] == [3.105e4, 2.795e5], "\(found)")
        #expect(found["joint"]?["forceN"] == [1000, 1000] && found["joint"]?["pressureMPa"] == [10, 10] && found["joint"]?["areaMm2"] == 100)
        #expect(found["coefficient"]?["K"] == 1e-5 && found["coefficient"]?["pairing"] == "compatible" && found["coefficient"]?["lubrication"] == "good")
        #expect(found["softer"]?["brinell"] == 95 && found["softer"]?["hardnessMPa"] == 931.6 && found["slidM"] == 1e4)
        #expect(found["note"]?.string?.contains("Rabinowicz") == true)
    }

    @Test func whetherTheAllowedDepthLastsTheCyclesIsSaid() throws {
        // 1e4 cycles wear 3.58 to 32.2 µm and the 0.1 mm lasts them; 1e5 wear 35.8 to 322 µm, which may pass it.
        #expect(
            try answer(cycles: 1e4, allowable: 0.1e-3)["verdict"]?.string
                == "bush, of aluminium, the softer, wears 3.58 to 32.2 µm deep in the 1e+04 cycles; it lasts them: the 0.1 mm allowed is worn in 3.11e+04 to 2.79e+05 cycles")
        #expect(
            try answer(cycles: 1e5, allowable: 0.1e-3)["verdict"]?.string
                == "bush, of aluminium, the softer, wears 35.8 to 322 µm deep in the 1e+05 cycles; it may wear past the 0.1 mm allowed before them: that takes 3.11e+04 to 2.79e+05 cycles")
        #expect(try answer(cycles: 1e5, allowable: nil)["cyclesToAllowable"] == nil)
    }
}

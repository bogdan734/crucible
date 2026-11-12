import Foundation
import Testing

@testable import CrucibleAssistant
@testable import CrucibleCAD

/// The `life` block of a strength answer in numbers and words, and the mistakes of an environment; no FreeCAD.
@MainActor @Suite struct CADLifeAnswerTests {
    private func material(_ name: String) -> CADMaterial {
        guard let found = CADMaterials.named(name) else { preconditionFailure("no \(name)") }
        return found
    }

    private func answer(_ name: String, _ environment: CADEnvironment, celsius: Double = 20, wall: Double?, factor: Double?, stress: Double?) -> [String: JSONValue] {
        let life = CADLife.of(material(name), in: environment, celsius: celsius, wall: wall, safetyFactor: factor, stress: stress, cycled: false)
        return ToolBox.lifeAnswer(life, material: material(name), environment: environment, stress: stress)
    }

    @Test func steelIsAnsweredInMicrometresMillimetresAndAThinnedMargin() {
        // C3 for 20 years: 119.8 to 279.9 µm from each face of a 3 mm wall, 2.44 to 2.76 mm left, a margin of 2 down to 1.323 to 1.693.
        let found = answer("steel", CADEnvironment(corrosivity: .c3, years: 20), wall: 3e-3, factor: 2, stress: 100e6)
        let corrosion = found["corrosion"]
        #expect(corrosion?["lossUmPerFace"] == [119.8, 279.9] && corrosion?["zincUmPerYear"] == [0.7, 2.1], "\(found)")
        #expect(corrosion?["thinnestWallMm"] == 3 && corrosion?["wallLeftMm"] == [2.44, 2.76] && corrosion?["safetyFactor"] == [1.323, 1.693], "\(found)")
        #expect(
            corrosion?["verdict"]?.string
                == "loses 120 to 280 µm from each face: its thinnest wall, 3 mm, keeps 2.44 to 2.76 mm; the safety factor falls to 1.32 to 1.69")
        #expect(corrosion?["note"]?.string?.contains("ISO 9224") == true && corrosion?["zincCoatYears"] == nil && found["flags"] == [])
    }

    @Test func aWallThatCanRustThroughAndACoatThatMayLastForEverAreToldSo() {
        // C5 for 20 years takes up to 200 · 20^0.575 = 1120 µm from each face: half a millimetre may be gone.
        let thin = answer("steel", CADEnvironment(corrosivity: .c5, years: 20), wall: 0.5e-3, factor: 3, stress: 50e6)
        #expect(thin["corrosion"]?["verdict"]?.string == "may rust through: its thinnest wall, 0.5 mm, can be gone within the years", "\(thin)")
        #expect(thin["corrosion"]?["wallLeftMm"] == [0, 0] && thin["corrosion"]?["safetyFactor"] == [0, 0])
        // 85 µm of zinc in C1 lasts 850 years at the most rate and for ever at the least.
        let coated = answer("steel", CADEnvironment(corrosivity: .c1, years: 50, zinc: 85e-6), wall: nil, factor: nil, stress: nil)
        #expect(coated["corrosion"]?["zincCoatYears"] == [850, .null] && coated["corrosion"]?["wallLeftMm"] == nil, "\(coated)")
    }

    @Test func absIsFlaggedInWords() {
        let found = answer("ABS", CADEnvironment(corrosivity: .c2, years: 5, outdoors: true), celsius: 40, wall: nil, factor: 2, stress: 20e6)
        #expect(found["corrosion"] == nil && found["heatAgeing"]?["hoursToHalfStrength"] == 400_000 && found["heatAgeing"]?["celsius"] == 40, "\(found)")
        #expect(found["heatAgeing"]?["note"]?.string?.contains("UL 746B") == true)
        guard case .array(let flags)? = found["flags"], flags.count == 2 else {
            Issue.record("two flags: \(found)")
            return
        }
        #expect(flags[0].string?.contains("its stress, 20 MPa, is above a third of its yield, 13.3 MPa") == true, "\(flags[0])")
        #expect(flags[1].string?.hasPrefix("ABS outdoors without a coat or a UV stabiliser") == true, "\(flags[1])")
    }

    @Test func twoMetalsThatTouchInWetAirAreFlaggedByTheLessNoble() {
        let materials = ["lower": material("steel"), "upper": material("aluminium")]
        let wet = ToolBox.galvanicWords([["lower", "upper"]], materials: materials, in: CADEnvironment(corrosivity: .c3, years: 10))
        #expect(wet.count == 1 && wet.first?.hasPrefix("upper, of aluminium, touches lower, of steel, in C3") == true, "\(wet)")
        #expect(ToolBox.galvanicWords([["lower", "upper"]], materials: materials, in: CADEnvironment(corrosivity: .c2, years: 10)).isEmpty)
    }

    @Test func aMistakeInAnEnvironmentIsNamed() throws {
        func message(_ work: () throws -> Void) -> String? {
            do {
                try work()
                return nil
            } catch let failure as ToolBox.Failure {
                return failure.message
            } catch {
                return "\(error)"
            }
        }
        let wrong = message { _ = try ToolBox.environment(["class": "C9", "years": 1]) }
        #expect(wrong?.hasPrefix("environment.class must be ISO 9223's class") == true, "\(wrong ?? "read")")
        #expect(try ToolBox.environment(nil) == nil)
        let coated = CADEnvironment(corrosivity: .c3, years: 20, zinc: 85e-6)
        let zinc = message { try ToolBox.zincNeedsSteel(coated, materials: [material("aluminium")], of: "bracket") }
        #expect(zinc == "environment.zincUm is a coat on carbon steel, and bracket has none: it is aluminium", "\(zinc ?? "taken")")
        #expect(message { try ToolBox.zincNeedsSteel(coated, materials: [material("aluminium"), material("steel")], of: "pair") } == nil)
    }
}

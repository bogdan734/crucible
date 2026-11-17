import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_stress` over a wind-tunnel project; FreeCAD builds the solid and CalculiX solves it, so the suite waits for
/// `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADStressToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    private func make(_ id: String, _ feature: JSONValue) async {
        _ = await call("cad_build", ["parts": [["id": .string(id), "features": [feature]]]])
    }

    private static func box(_ size: [JSONValue]) -> JSONValue { ["kind": "box", "id": "body", "size": .array(size)] }

    private let held: JSONValue = [["face": "left"]]
    private func pushed(_ force: [JSONValue]) -> JSONValue { [["region": ["face": "right"], "force": .array(force)]] }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aBeamThatHoldsIsAnsweredInMillimetresAndMegapascals() async throws {
        await make("beam", Self.box([100, 10, 10]))
        let outcome = await call("cad_stress", ["part": "beam", "material": "steel", "supports": held, "loads": pushed([0, 0, -100])])
        let result = outcome.result
        #expect(result["error"] == nil, "\(result)")
        #expect(result["verdict"]?.string?.hasPrefix("holds:") == true, "\(result["verdict"] ?? "none")")
        // Root stress M c / I = 60 MPa, tip F L^3 / (3 E I) = 0.1905 mm.
        #expect((3.5...4.5).contains(number(result["safetyFactor"])), "\(number(result["safetyFactor"]))")
        #expect((53...66).contains(number(result["peakStress"]?["MPa"])), "\(number(result["peakStress"]?["MPa"]))")
        #expect((53...62).contains(number(result["stressAwayFromSupports"]?["MPa"])), "\(number(result["stressAwayFromSupports"]?["MPa"]))")
        #expect(abs(number(result["movement"]?["largestMm"]) - 0.1905) < 0.006, "\(number(result["movement"]?["largestMm"])) mm")
        guard case .array(let direction)? = result["movement"]?["directionMm"], direction.count == 3 else {
            Issue.record("no direction: \(result)")
            return
        }
        #expect(number(direction[2]) < 0, "down: \(direction)")
        #expect(abs(number(result["massKg"]) - 0.0785) < 1e-4 && result["material"]?["name"]?.string == "steel" && number(result["material"]?["yieldMPa"]) == 235)
        #expect(number(result["mesh"]?["elements"]) > 1000 && outcome.edits.isEmpty, "the model is not changed")
        await builder.stop()
    }

    @Test func aCallThatNamesNoMaterialIsAboutTheOneThePartHas() async throws {
        _ = await call("cad_build", ["parts": [["id": "beam", "material": "aluminium", "features": [Self.box([100, 10, 10])]]]])
        let result = await call("cad_stress", ["part": "beam", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(result["error"] == nil, "\(result)")
        #expect(result["material"]?["name"]?.string == "aluminium" && number(result["material"]?["yieldMPa"]) == 276, "\(result["material"] ?? "none")")
        // 100 × 10 × 10 mm of aluminium at 2700 kg/m³.
        #expect(abs(number(result["massKg"]) - 0.027) < 1e-4, "\(number(result["massKg"]))")
        await builder.stop()
    }

    @Test func aPartMadeOfACardIsCheckedAgainstIt() async throws {
        // A card of one's own, 42CrMo4 at 750 MPa, named by the part: the study takes its yield and its density; named in the call by
        // its name it is the same; a card that does not read is said.
        _ = await call("add_component", ["kind": "material", "name": "42CrMo4", "values": ["youngs": "210 GPa", "poisson": "0.3", "density": "7850 kg/m3", "yieldStrength": "750 MPa"]])
        let card = try #require(store.graph.components.values.first { $0.kind == "material" })
        await make("beam", Self.box([100, 10, 10]))
        let made = await call("set_parameter", ["component": "beam", "key": "materialCard", "value": .string(card.id.raw)]).result
        #expect(made["error"] == nil, "\(made)")
        let result = await call("cad_stress", ["part": "beam", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(result["material"]?["name"]?.string == "42CrMo4" && number(result["material"]?["yieldMPa"]) == 750, "\(result)")
        #expect(abs(number(result["massKg"]) - 0.0785) < 1e-4, "\(number(result["massKg"]))")
        let named = await call("cad_stress", ["part": "beam", "material": "42crmo4", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(named["material"]?["name"]?.string == "42CrMo4", "\(named)")
        _ = await call("set_parameter", ["component": .string(card.id.raw), "key": "yieldStrength", "value": "0"])
        let broken = await call("cad_stress", ["part": "beam", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(broken["error"]?.string == "material 42CrMo4 needs its yield strength: a card of one's own is filled from measured numbers", "\(broken)")
        // A part of the table's steel stays of it beside a card of the same name.
        _ = await call("add_component", ["kind": "material", "name": "Steel", "values": ["youngs": "200 GPa", "poisson": "0.3", "density": "7800 kg/m3", "yieldStrength": "999 MPa"]])
        let cleared = await call("set_parameter", ["component": "beam", "key": "materialCard", "value": ""]).result
        #expect(cleared["error"] == nil, "\(cleared)")
        _ = await call("set_parameter", ["component": "beam", "key": "material", "value": "steel"])
        let table = await call("cad_stress", ["part": "beam", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(number(table["material"]?["yieldMPa"]) == 235, "\(table)")
        let modes = await call("cad_modes", ["part": "beam", "supports": held, "count": 1]).result
        #expect(modes["material"]?["name"]?.string == "steel", "\(modes)")
        let heat = await call("cad_heat", ["part": "beam", "held": [["region": ["face": "left"], "celsius": 100], ["region": ["face": "right"], "celsius": 20]]]).result
        #expect(heat["material"]?["name"]?.string == "steel", "\(heat)")
        await builder.stop()
    }

    @Test func whatIsOddAboutACardIsSaidWithEveryStudyOfIt() async throws {
        // A density typed in kg/m³ that was in g/cm³: each study runs on what was typed and says the slipped unit; the table's steel
        // says nothing more.
        _ = await call("add_component", ["kind": "material", "name": "Сплав", "values": ["youngs": "70 GPa", "poisson": "0.33", "density": "2.7 kg/m3", "yieldStrength": "250 MPa", "conductivity": "150 W/(m*K)", "expansion": "23 um/(m*K)"]])
        let card = try #require(store.graph.components.values.first { $0.kind == "material" })
        await make("beam", Self.box([100, 10, 10]))
        _ = await call("set_parameter", ["component": "beam", "key": "materialCard", "value": .string(card.id.raw)])
        let said: JSONValue = ["material Сплав: its stiffness over its density, 2.59e+04 MN·m/kg, is outside 0.1 to 200, where the solids one knows lie: a slipped unit?"]
        let stress = await call("cad_stress", ["part": "beam", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(stress["materialNotes"] == said, "\(stress)")
        let modes = await call("cad_modes", ["part": "beam", "supports": held, "count": 1]).result
        #expect(modes["materialNotes"] == said, "\(modes)")
        let heat = await call("cad_heat", ["part": "beam", "held": [["region": ["face": "left"], "celsius": 100], ["region": ["face": "right"], "celsius": 20]]]).result
        #expect(heat["materialNotes"] == said, "\(heat)")
        _ = await call("set_parameter", ["component": "beam", "key": "materialCard", "value": ""])
        _ = await call("set_parameter", ["component": "beam", "key": "material", "value": "steel"])
        let plain = await call("cad_stress", ["part": "beam", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(plain["error"] == nil && plain["materialNotes"] == nil, "\(plain)")
        await builder.stop()
    }

    @Test func aPartOfACompositeCardIsCheckedAgainstItsDesignStress() async throws {
        // Glass in epoxy, quasi-isotropic, kept with its design stress and made the beam's material: the study takes the laminate.
        await make("beam", Self.box([100, 10, 10]))
        let kept = await call("composite", ["reinforcement": "E-glass", "matrix": "epoxy", "share": 0.6, "name": "GFRP", "strengthMPa": 150, "parts": ["beam"]]).result
        #expect(kept["error"] == nil, "\(kept)")
        let result = await call("cad_stress", ["part": "beam", "supports": held, "loads": pushed([0, 0, -100])]).result
        #expect(result["material"]?["name"]?.string == "GFRP" && number(result["material"]?["yieldMPa"]) == 150, "\(result)")
        var notes: [JSONValue] = []
        if case .array(let said)? = result["materialNotes"] { notes = said }
        #expect(notes.count == 1 && notes.first?.string?.contains("delamination") == true, "\(result)")
        #expect(abs(number(result["massKg"]) - 0.02004) < 1e-4, "\(number(result["massKg"]))")
        await builder.stop()
    }

    @Test func aPartThatYieldsOnlyAtTheSupportIsToldSoAndJudgedAwayFromIt() async throws {
        await make("bar", Self.box([100, 10, 5]))
        // 5 kN on 50 mm2 is 100 MPa. The clamp's edges show 139 MPa and more on finer meshes: a figure of the mesh.
        let soft: JSONValue = [
            "part": "bar", "material": "soft steel", "youngsGPa": 210, "poisson": 0.3, "densityKgM3": 7850, "yieldMPa": 120,
            "supports": held, "loads": pushed([5000, 0, 0]),
        ]
        let result = await call("cad_stress", soft).result
        #expect(result["error"] == nil, "\(result)")
        #expect(result["verdict"]?.string?.hasPrefix("yields only at a support") == true, "\(result["verdict"] ?? "none")")
        #expect(number(result["safetyFactor"]) < 1 && number(result["safetyFactorAwayFromSupports"]) > 1, "\(result["safetyFactor"] ?? "none") \(result["safetyFactorAwayFromSupports"] ?? "none")")
        #expect(result["material"]?["name"]?.string == "soft steel" && number(result["material"]?["yieldMPa"]) == 120)
        await builder.stop()
    }

    @Test func aPartThatYieldsAwayFromTheSupportsIsToldWhere() async throws {
        await make("bar", Self.box([100, 10, 5]))
        let result = await call("cad_stress", ["part": "bar", "material": "ABS", "supports": held, "loads": pushed([5000, 0, 0])]).result
        #expect(result["verdict"]?.string?.hasPrefix("yields:") == true, "\(result["verdict"] ?? "none")")
        #expect(number(result["safetyFactorAwayFromSupports"]) < 1 && abs(number(result["stressAwayFromSupports"]?["MPa"]) - 100) < 5)
        await builder.stop()
    }

    @Test func aBeamUnderItsOwnWeightIsAskedWithGravityAlone() async throws {
        await make("beam", Self.box([500, 10, 10]))
        let result = await call("cad_stress", ["part": "beam", "material": "steel", "supports": held, "gravity": true, "meshSize": 4]).result
        #expect(result["error"] == nil, "\(result)")
        // 500 mm of 10 x 10 mm steel: rho g A L^4 / (8 E I) = 0.3437 mm at the tip.
        #expect(abs(number(result["movement"]?["largestMm"]) - 0.3437) < 0.01, "\(result["movement"] ?? "none")")
        await builder.stop()
    }

    @Test func aColumnPressedEndOnIsToldWhenItBuckles() async throws {
        await make("column", Self.box([10, 10, 200]))
        let pressed: JSONValue = [["region": ["face": "top"], "force": [0, 0, -1000]]]
        let result = await call(
            "cad_stress", ["part": "column", "material": "steel", "supports": [["face": "bottom"]], "loads": pressed, "buckling": true, "meshSize": 2.5]).result
        #expect(result["error"] == nil, "\(result)")
        // Euler for a column held at its foot: pi^2 E I / (4 L^2) = 10.8 kN against the 1 kN pushing it.
        #expect(abs(number(result["buckling"]?["factor"]) - 10.8) / 10.8 < 0.03, "\(result["buckling"] ?? "none")")
        #expect(result["buckling"]?["verdict"]?.string?.hasPrefix("buckles when the loads are 10.8 times larger") == true, "\(result["buckling"] ?? "none")")
        #expect(result["verdict"]?.string?.hasPrefix("holds:") == true, "10 MPa is far from yielding: \(result["verdict"] ?? "none")")
        func bowed(_ newtons: Double) async -> JSONValue? {
            let loads: JSONValue = [["region": ["face": "top"], "force": [0, 0, .number(-newtons)]]]
            let found = await call("cad_stress", ["part": "column", "material": "steel", "supports": [["face": "bottom"]], "loads": loads, "buckling": true, "meshSize": 2.5])
            return found.result["buckling"]?["verdict"]
        }
        #expect(await bowed(20000)?.string?.hasPrefix("buckles before these loads are reached, at 0.54 of them") == true)
        #expect(await bowed(-1000)?.string?.hasPrefix("does not buckle under these loads") == true)
        let plain = await call("cad_stress", ["part": "column", "material": "steel", "supports": [["face": "bottom"]], "loads": pressed, "meshSize": 2.5]).result
        #expect(plain["buckling"] == nil, "asked for only when wanted")
        let word = await call("cad_stress", ["part": "column", "material": "steel", "supports": [["face": "bottom"]], "loads": pressed, "buckling": "yes"]).result
        #expect(word["error"]?.string == "buckling must be true or false", "\(word)")
        await builder.stop()
    }

    @Test func aPlasticStudySaysHowFarThePartFlowsAndWhenItGivesWay() async throws {
        await make("bar", Self.box([200, 10, 10]))
        // 25 kN on 100 mm2 of steel that does not harden: it carries 23.5 kN, 94 % of that, and gives way.
        let pulled = await call("cad_stress", ["part": "bar", "material": "steel", "supports": held, "loads": pushed([25000, 0, 0]), "plastic": true, "meshSize": 5]).result
        #expect(pulled["error"] == nil, "\(pulled)")
        #expect(pulled["verdict"]?.string?.hasPrefix("gives way: it carries about 94 % of these loads") == true, "\(pulled["verdict"] ?? "none")")
        #expect(abs(number(pulled["carried"]) - 0.94) < 0.02, "\(pulled["carried"] ?? "none")")
        // 20 kN is 200 MPa: below the yield, it does not flow at all.
        let below = await call("cad_stress", ["part": "bar", "material": "steel", "supports": held, "loads": pushed([20000, 0, 0]), "plastic": true, "meshSize": 5]).result
        #expect(below["verdict"]?.string?.hasPrefix("holds without flowing") == true && below["safetyFactor"] == nil, "\(below)")
        // 30 kN with 2100 MPa of hardening: 300 MPa, and 65 / 2100 = 3.1 % of plastic strain all along it.
        let flowing = await call(
            "cad_stress", ["part": "bar", "material": "steel", "supports": held, "loads": pushed([30000, 0, 0]), "plastic": true, "hardeningMPa": 2100, "meshSize": 5]).result
        #expect(flowing["verdict"]?.string?.hasPrefix("flows and carries the loads") == true, "\(flowing["verdict"] ?? "none")")
        #expect(number(flowing["plasticStrain"]?["largestPercent"]) > 3.1, "\(flowing["plasticStrain"] ?? "none")")
        await builder.stop()
    }

    @Test func aCycledBarIsToldWhetherItLastsAndHowLong() async throws {
        await make("bar", Self.box([100, 10, 10]))
        func cycled(_ newtons: Double, _ cycle: JSONValue, material: String = "steel", environment: JSONValue? = nil) async -> JSONValue {
            var arguments: [String: JSONValue] = ["part": "bar", "material": .string(material), "supports": held, "loads": pushed([.number(newtons), 0, 0]), "cycle": cycle]
            arguments["environment"] = environment
            return await call("cad_stress", .object(arguments)).result
        }
        // +-10 kN on 100 mm2: 100 MPa back and forth against S235's 130 after Marin's factors: under its endurance limit, which C3 takes away.
        let lasting = await cycled(10_000, ["ratio": -1], environment: ["class": "C3", "years": 20])
        let fatigue = lasting["fatigue"]
        #expect(lasting["error"] == nil && lasting["verdict"]?.string?.hasPrefix("holds:") == true, "\(lasting)")
        #expect(fatigue?["verdict"]?.string?.hasPrefix("lasts for ever: the cycle stays under the endurance limit") == true, "\(fatigue ?? "none")")
        #expect(abs(number(fatigue?["safetyFactor"]) - 1.301) < 0.07 && fatigue?["lifeCycles"] == nil, "\(fatigue ?? "none")")
        #expect(abs(number(fatigue?["strengthMPa"]) - 130.1) < 0.1 && number(fatigue?["factors"]?["reliability"]) == 0.897, "\(fatigue ?? "none")")
        #expect(number(fatigue?["meanMPa"]) == 0 && abs(number(fatigue?["amplitudeMPa"]) - 100) < 5, "\(fatigue ?? "none")")
        #expect(fatigue?["assumptions"]?.string?.contains("notch") == true && fatigue?["source"]?.string?.contains("Shigley") == true, "\(fatigue ?? "none")")
        let wet = lasting["life"]?["flags"]
        #expect(wet == ["in C3 corrosion takes away the endurance limit of loads that come and go: a fatigue verdict of for ever does not stand, and corrosion fatigue is not counted"], "\(wet ?? "none")")
        // +-20 kN for 1e5 cycles: 200 MPa, which Basquin's line gives about 4e4 cycles.
        let short = await cycled(20_000, ["ratio": -1, "cycles": 1e5])["fatigue"]
        #expect(short?["verdict"]?.string?.hasPrefix("fails after about ") == true && short?["verdict"]?.string?.contains("before the 1e+05 asked") == true, "\(short ?? "none")")
        #expect((2.5e4...4.5e4).contains(number(short?["lifeCycles"])) && number(short?["safetyFactor"]) < 1, "\(short ?? "none")")
        // Aluminium has no endurance limit: it holds at 5e8 cycles and still has a life.
        let aluminium = await cycled(5000, ["ratio": -1], material: "aluminium")["fatigue"]
        #expect(aluminium?["verdict"]?.string?.contains("no endurance limit") == true && number(aluminium?["lifeCycles"]) > 5e8, "\(aluminium ?? "none")")
        // A steady load is one that stays while the others come and go; without a cycle it is a mistake.
        let steady: JSONValue = [["region": ["face": "right"], "force": [100, 0, 0], "steady": true]]
        let alone = await call("cad_stress", ["part": "bar", "material": "steel", "supports": held, "loads": steady]).result["error"]?.string
        #expect(alone?.hasPrefix("loads[0].steady goes with cycle") == true, "\(alone ?? "none")")
        let noData = await cycled(100, ["ratio": -1], material: "ABS")["error"]?.string
        #expect(noData == "material ABS has no fatigue data: its endurance is not known here", "\(noData ?? "none")")
        let wrong = await cycled(100, ["ratio": 2])["error"]?.string
        #expect(wrong?.hasPrefix("cycle: ratio must be below 1") == true, "\(wrong ?? "none")")
        await builder.stop()
    }

    @Test func aSteelPlateInWetAirThinsAndItsMarginFalls() async throws {
        await make("plate", Self.box([100, 40, 4]))
        let air: JSONValue = ["class": "C3", "years": 20]
        let result = await call("cad_stress", ["part": "plate", "material": "steel", "supports": held, "loads": pushed([0, 0, -20]), "environment": air]).result
        #expect(result["error"] == nil, "\(result)")
        // The print check finds the plate's 4 mm; each face loses 119.8 to 279.9 µm, and the margin falls by the square of what is left.
        let life = result["life"], corrosion = life?["corrosion"], wall = number(corrosion?["thinnestWallMm"])
        #expect(abs(wall - 4) < 0.05, "\(life ?? "none")")
        guard case .array(let left)? = corrosion?["wallLeftMm"], case .array(let margin)? = corrosion?["safetyFactor"], left.count == 2, margin.count == 2 else {
            Issue.record("no wall left: \(life ?? "none")")
            return
        }
        #expect(abs(number(left[0]) - (wall - 0.5599)) < 0.01 && abs(number(left[1]) - (wall - 0.2396)) < 0.01, "\(left)")
        let factor = number(result["safetyFactor"])
        #expect(abs(number(margin[0]) / (factor * pow(number(left[0]) / wall, 2)) - 1) < 3e-3, "\(margin) of \(factor)")
        #expect(abs(number(margin[1]) / (factor * pow(number(left[1]) / wall, 2)) - 1) < 3e-3, "\(margin) of \(factor)")
        #expect(life?["environment"]?.string == "C3, urban or a mild coast, for 20 years at 20 °C" && life?["flags"] == [], "\(life ?? "none")")
        // Zinc on a part of aluminium is a mistake, named before any solve.
        let coated: JSONValue = ["class": "C3", "years": 20, "zincUm": 85]
        let zinc = await call("cad_stress", ["part": "plate", "material": "aluminium", "supports": held, "loads": pushed([0, 0, -20]), "environment": coated])
        #expect(zinc.result["error"]?.string == "environment.zincUm is a coat on carbon steel, and plate has none: it is aluminium", "\(zinc.result)")
        await builder.stop()
    }

    @Test func aMistakeIsAnsweredWithItsPlaceAndWhatWouldWork() async throws {
        await make("rod", ["kind": "cylinder", "id": "rod", "radius": 5, "height": 50])
        let unknown = await call("cad_stress", ["part": "rod", "material": "brass", "supports": held, "loads": pushed([0, 0, -1])]).result["error"]?.string
        #expect(unknown?.contains("brass") == true && unknown?.contains("youngsGPa") == true, "\(unknown ?? "none")")
        let nowhere = await call("cad_stress", ["part": "rod", "material": "steel", "supports": held, "loads": [["region": ["face": "top"], "force": [0, 0, -1]]]]).result["error"]?.string
        #expect(nowhere?.hasPrefix("supports[0]") == true && nowhere?.contains("no flat face looking left") == true, "\(nowhere ?? "none")")
        let notAPart = await call("cad_stress", ["part": "tunnel", "material": "steel", "supports": held, "loads": pushed([0, 0, -1])]).result["error"]?.string
        #expect(notAPart?.contains("wind_tunnel") == true, "\(notAPart ?? "none")")
        let nothing = await call("cad_stress", ["part": "ghost", "material": "steel", "supports": held, "loads": pushed([0, 0, -1])]).result["error"]?.string
        #expect(nothing?.contains("no component ghost") == true, "\(nothing ?? "none")")
        let noLoads = await call("cad_stress", ["part": "rod", "material": "steel", "supports": held]).result["error"]?.string
        #expect(noLoads?.contains("loads is required") == true, "\(noLoads ?? "none")")
        await builder.stop()
    }
}

import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_stress` asked of an assembly; FreeCAD builds and fuses the parts and CalculiX solves them, so the suite waits for
/// `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADAssemblyStressToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: "cad_stress", arguments: arguments), turn: UUID())
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    /// A block 10 x 10 x 20 mm of steel on the ground and one of aluminium on top of it.
    private func stack() async {
        let lower: JSONValue = ["id": "lower", "name": "Lower", "material": "steel", "features": [["kind": "box", "id": "body", "size": [10, 10, 20]]]]
        let upper: JSONValue = ["id": "upper", "name": "Upper", "material": "aluminium", "z": "20 mm", "features": [["kind": "box", "id": "body", "size": [10, 10, 20]]]]
        let outcome = await tools.call(
            ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "stack", "name": "Stack", "parts": [lower, upper], "ground": "lower", "mates": []]), turn: UUID())
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    private let held: JSONValue = [["part": "lower", "face": "bottom"]]
    private let pressed: JSONValue = [["region": ["part": "upper", "face": "top"], "force": [0, 0, -10000]]]

    @Test func aScrewThroughTwoPlatesIsTightenedAndItsJointJudgedAtItsLeastPreload() async throws {
        let plate: JSONValue = [
            ["kind": "box", "id": "block", "size": [40, 40, 10], "at": [-20, -20, 0]], ["kind": "cylinder", "id": "hole", "radius": 4.5, "height": 10],
            ["kind": "cut", "id": "plate", "base": "block", "tool": "hole"],
        ]
        let screw: JSONValue = [
            ["kind": "cylinder", "id": "head", "radius": 7, "height": 5, "at": [0, 0, -5]], ["kind": "cylinder", "id": "shank", "radius": 4, "height": 20],
            ["kind": "union", "id": "headed", "base": "head", "tool": "shank"], ["kind": "cylinder", "id": "nut", "radius": 7, "height": 5, "at": [0, 0, 20]],
            ["kind": "union", "id": "screw", "base": "headed", "tool": "nut"],
        ]
        let parts: JSONValue = [
            ["id": "lower", "name": "Lower", "material": "aluminium", "features": plate], ["id": "upper", "name": "Upper", "material": "aluminium", "z": "10 mm", "features": plate],
            ["id": "bolt", "name": "Bolt", "material": "steel", "features": screw],
        ]
        let built = await tools.call(ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "joint", "name": "Joint", "parts": parts, "ground": "lower", "mates": []]), turn: UUID())
        #expect(built.result["error"] == nil, "\(built.result)")
        let result = await call(["part": "joint", "supports": held, "screws": [["part": "bolt", "size": "M8", "torqueNm": 25]], "meshSize": 2]).result
        #expect(result["error"] == nil, "\(result)")
        guard case .array(let screws)? = result["screws"], screws.count == 1, case .array(let joints)? = result["joints"] else {
            Issue.record("no screws or joints: \(result)")
            return
        }
        // 25 N·m on an M8 at a friction of 0.12: 18.4 kN at most, 18.4 / 1.6 less settling at least, within the 18.6 kN of class 8.8.
        #expect(abs(number(screws[0]["preloadKN"]?["most"]) - 18.4) < 0.05 && screws[0]["verdict"]?.string?.hasPrefix("tightened within its limit") == true, "\(screws[0])")
        let plates = try #require(joints.first { $0["between"] == ["lower", "upper"] })
        #expect(plates["verdict"]?.string?.hasPrefix("stays shut at the screws' least preload") == true && number(plates["clampAtMostPreloadKN"]) > 18, "\(plates)")
        #expect(result["note"]?.string?.contains("tightened by superposition") == true, "\(result["note"] ?? "none")")
        let doubled = await call(["part": "joint", "supports": held, "screws": [["part": "bolt", "size": "M8", "torqueNm": 25, "preloadKN": 10]]]).result["error"]?.string
        #expect(doubled == "screws[0]: give either a torque or a preload", "\(doubled ?? "none")")
        await builder.stop()
    }

    @Test func aButtWeldPulledBackAndForthIsAnsweredByItsCategory() async throws {
        let plate: JSONValue = [["kind": "box", "id": "plate", "size": [50, 20, 10]]]
        let parts: JSONValue = [
            ["id": "left", "name": "Left", "material": "steel", "features": plate], ["id": "right", "name": "Right", "material": "steel", "x": "50 mm", "features": plate],
        ]
        let built = await tools.call(ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "butt", "name": "Butt", "parts": parts, "ground": "left", "mates": []]), turn: UUID())
        #expect(built.result["error"] == nil, "\(built.result)")
        let result = await call([
            "part": "butt", "supports": [["part": "left", "face": "left"]], "loads": [["region": ["part": "right", "face": "right"], "force": [10000, 0, 0]]],
            "welded": [["between": ["left", "right"]]], "cycle": ["ratio": -1, "cycles": 1e6], "meshSize": 2.5, "environment": ["class": "C3", "years": 20],
        ]).result
        #expect(result["error"] == nil, "\(result)")
        guard case .array(let welds)? = result["welds"], welds.count == 1 else {
            Issue.record("no welds: \(result)")
            return
        }
        // ±10 kN on 200 mm²: a range of 100 MPa, 4.7e5 cycles at category 71: short of the million asked.
        #expect(abs(number(welds[0]["rangeMPa"]) - 100) < 1 && abs(number(welds[0]["lifeCycles"]) - 4.7e5) / 4.7e5 < 0.03, "\(welds[0])")
        #expect(welds[0]["verdict"]?.string?.hasPrefix("fails after about") == true && welds[0]["verdict"]?.string?.contains("before the 1e+06 asked") == true, "\(welds[0])")
        // In C3 each welded part loses the endurance limit to corrosion.
        guard case .array(let lives)? = result["life"]?["parts"], lives.count == 2 else {
            Issue.record("no lives: \(result)")
            return
        }
        #expect(lives.allSatisfy { life in
            guard case .array(let flags)? = life["flags"] else { return false }
            return flags.first?.string?.hasPrefix("in C3 corrosion takes away the endurance limit") == true
        }, "\(lives)")
        await builder.stop()
    }

    @Test func aStackIsAnsweredPartByPartWithItsJointBonded() async throws {
        await stack()
        let outcome = await call(["part": "stack", "supports": held, "loads": pressed, "meshSize": 2.5])
        let result = outcome.result
        #expect(result["error"] == nil, "\(result)")
        #expect(result["verdict"]?.string?.hasPrefix("holds: the most loaded part, lower") == true, "\(result["verdict"] ?? "none")")
        guard case .array(let parts)? = result["parts"], parts.count == 2 else {
            Issue.record("no parts: \(result)")
            return
        }
        // Both carry about 100 MPa; the steel, at 235 MPa, has the smaller margin than the aluminium at 276.
        #expect(parts[0]["part"]?.string == "lower" && parts[0]["material"]?.string == "steel" && parts[1]["material"]?.string == "aluminium", "\(parts)")
        // Steel and aluminium in a row: F L / A (1 / Es + 1 / Ea) = 0.0385 mm.
        #expect(abs(number(result["movement"]?["largestMm"]) - 0.0385) / 0.0385 < 0.03, "\(result["movement"] ?? "none")")
        guard case .array(let joints)? = result["joints"], joints.count == 1 else {
            Issue.record("no joints: \(result)")
            return
        }
        #expect(joints[0]["verdict"]?.string?.hasPrefix("stays shut") == true && joints[0]["between"] == ["lower", "upper"], "\(joints[0])")
        #expect(result["note"]?.string?.contains("bonded") == true && outcome.edits.isEmpty, "\(result)")
        // Pulled apart instead, the joint would open all over.
        let pulled = await call(["part": "stack", "supports": held, "loads": [["region": ["part": "upper", "face": "top"], "force": [0, 0, 10000]]], "meshSize": 2.5]).result
        guard case .array(let opened)? = pulled["joints"], let verdict = opened.first?["verdict"]?.string else {
            Issue.record("no joints: \(pulled)")
            return
        }
        #expect(verdict.hasPrefix("opens over 100 % of it"), "\(verdict)")
        #expect(abs(number(result["massKg"]) - 0.0211) < 1e-4, "15.7 g of steel and 5.4 of aluminium: \(result["massKg"] ?? "none")")
        await builder.stop()
    }

    @Test func aBlockMovedAlongAPlateIsAnsweredWithItsContactAndItsFriction() async throws {
        // A steel block of 10 x 10 x 5 mm a hundredth of a millimetre above a plate of 30 x 30 x 5 mm; the block's top moved down by that
        // and 0.002 mm more, and 0.05 mm along: the parts touch, not bonded, and the block slides with Coulomb's friction.
        let plate: JSONValue = ["id": "plate", "name": "Plate", "material": "steel", "features": [["kind": "box", "id": "body", "size": [30, 30, 5]]]]
        let block: JSONValue = ["id": "block", "name": "Block", "material": "steel", "x": "10 mm", "y": "10 mm", "z": "5.01 mm", "features": [["kind": "box", "id": "body", "size": [10, 10, 5]]]]
        let built = await tools.call(
            ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "pair", "name": "Pair", "parts": [plate, block], "ground": "plate", "mates": []]), turn: UUID())
        #expect(built.result["error"] == nil, "\(built.result)")
        let outcome = await call([
            "part": "pair", "supports": [["part": "plate", "face": "bottom"]], "contacts": [["between": ["block", "plate"], "friction": 0.3]],
            "loads": [["region": ["part": "block", "face": "top"], "displacement": [0.05, 0, -0.012]]], "meshSize": 3,
        ])
        let result = outcome.result
        #expect(result["error"] == nil, "\(result)")
        guard case .array(let contacts)? = result["contacts"], let found = contacts.first else {
            Issue.record("no contacts: \(result)")
            return
        }
        #expect(found["between"] == ["block", "plate"], "\(found)")
        #expect(abs(number(found["shearOverNormal"]) - 0.3) < 0.02, "\(found)")
        #expect(found["verdict"]?.string?.hasPrefix("slides") == true, "\(found["verdict"] ?? "none")")
        #expect(abs(number(found["areaMm2"]) - 100) < 5 && number(found["normalForceN"]) > 1000, "\(found)")
        #expect(abs(number(found["patchRadiusMm"]) - 5.64) < 0.3, "the circle of 100 mm2: \(found["patchRadiusMm"] ?? "none")")
        #expect(abs(number(found["meanPressureMPa"]) * number(found["areaMm2"]) / number(found["normalForceN"]) - 1) < 0.02, "\(found)")
        #expect(abs(number(found["shearForceN"]) / number(found["normalForceN"]) - number(found["shearOverNormal"])) < 0.01 && number(found["frictionCoefficient"]) == 0.3, "\(found)")
        #expect(result["trust"]?.string?.contains("Hertz") == true && outcome.edits.isEmpty, "\(result)")
        // What is for a bonded assembly is refused before the solver starts.
        let humid = await call([
            "part": "pair", "supports": [["part": "plate", "face": "bottom"]], "contacts": [["between": ["block", "plate"]]], "environment": ["class": "C3", "years": 10],
            "loads": [["region": ["part": "block", "face": "top"], "displacement": [0, 0, -0.012]]],
        ])
        #expect(humid.result["error"]?.string?.contains("environment is asked of a bonded assembly") == true, "\(humid.result)")
        let weighed = await call([
            "part": "pair", "supports": [["part": "plate", "face": "bottom"]], "contacts": [["between": ["block", "plate"]]], "gravity": true,
            "loads": [["region": ["part": "block", "face": "top"], "displacement": [0, 0, -0.012]]],
        ])
        #expect(weighed.result["error"]?.string?.contains("gravity is no member of a study of contacts") == true, "\(weighed.result)")
        await builder.stop()
    }

    @Test func aBlockPressedOnAPlateByAForceIsAnsweredWithHowFarItsFaceWent() async throws {
        // The block a hundredth of a millimetre above the plate, its top pushed down by 2 kN: nothing but the plate holds the block, so
        // its top is moved down until it bears that, the hundredth and a little more.
        let plate: JSONValue = ["id": "plate", "name": "Plate", "material": "steel", "features": [["kind": "box", "id": "body", "size": [30, 30, 5]]]]
        let block: JSONValue = ["id": "block", "name": "Block", "material": "steel", "x": "10 mm", "y": "10 mm", "z": "5.01 mm", "features": [["kind": "box", "id": "body", "size": [10, 10, 5]]]]
        let built = await tools.call(
            ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "pair", "name": "Pair", "parts": [plate, block], "ground": "plate", "mates": []]), turn: UUID())
        #expect(built.result["error"] == nil, "\(built.result)")
        let result = await call([
            "part": "pair", "supports": [["part": "plate", "face": "bottom"]], "contacts": [["between": ["block", "plate"]]],
            "loads": [["region": ["part": "block", "face": "top"], "force": [0, 0, -2000]]], "meshSize": 3,
        ]).result
        #expect(result["error"] == nil, "\(result)")
        guard case .array(let contacts)? = result["contacts"], let found = contacts.first else {
            Issue.record("no contacts: \(result)")
            return
        }
        #expect(abs(number(found["normalForceN"]) / 2000 - 1) < 0.01, "\(found)")
        #expect(number(result["faceMovedMm"]) > 0.01 && number(result["faceMovedMm"]) < 0.012, "\(result["faceMovedMm"] ?? "none")")
        #expect(result["trust"]?.string?.contains("press's platen") == true, "\(result["trust"] ?? "none")")
        await builder.stop()
    }

    @Test func aBlockStrikingAPlateIsAnsweredWithItsStopAndWhetherTheMetalFlows() async throws {
        // 0.5 kg of steel at 2 m/s, a joule, on a plate of 30 x 30 x 5 mm; the block's top may go 0.08 mm down, a hundredth of it to close
        // the gap. A block and a plate are a spring of some 1.6e9 N/m (with the contact), which stops the body in 0.034 mm with some 56 kN.
        let plate: JSONValue = ["id": "plate", "name": "Plate", "material": "steel", "features": [["kind": "box", "id": "body", "size": [30, 30, 5]]]]
        let block: JSONValue = ["id": "block", "name": "Block", "material": "steel", "x": "10 mm", "y": "10 mm", "z": "5.01 mm", "features": [["kind": "box", "id": "body", "size": [10, 10, 5]]]]
        let built = await tools.call(
            ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "pair", "name": "Pair", "parts": [plate, block], "ground": "plate", "mates": []]), turn: UUID())
        #expect(built.result["error"] == nil, "\(built.result)")
        func strike(push: Double, mass: Double = 0.5, speed: Double = 2) async -> ToolOutcome {
            await call([
                "part": "pair", "supports": [["part": "plate", "face": "bottom"]], "contacts": [["between": ["block", "plate"]]],
                "loads": [["region": ["part": "block", "face": "top"], "displacement": [0, 0, .number(-push)]]],
                "impact": ["mass": .number(mass), "speed": .number(speed)], "meshSize": 3,
            ])
        }
        let outcome = await strike(push: 0.08)
        let result = outcome.result
        #expect(result["error"] == nil && outcome.edits.isEmpty, "\(result)")
        #expect(abs(number(result["energyJ"]) - 1) < 1e-9, "\(result)")
        #expect(number(result["approachMm"]) > 0.02 && number(result["approachMm"]) < 0.06, "\(result["approachMm"] ?? "none")")
        #expect(number(result["peakForceN"]) > 2e4 && number(result["peakForceN"]) < 1.2e5, "\(result["peakForceN"] ?? "none")")
        #expect(abs(number(result["decelerationG"]) * 9.80665 * 0.5 / number(result["peakForceN"]) - 1) < 0.01, "g is the force over the weight: \(result)")
        #expect(number(result["durationUs"]) > 25 && number(result["durationUs"]) < 120, "\(result["durationUs"] ?? "none")")
        #expect(abs(number(result["patchRadiusMm"]) - 5.64) < 0.4, "the circle of 100 mm2: \(result["patchRadiusMm"] ?? "none")")
        let patch = Double.pi * number(result["patchRadiusMm"]) * number(result["patchRadiusMm"])
        #expect(abs(number(result["meanPressureMPa"]) * patch / number(result["peakForceN"]) - 1) < 0.05, "the mean pressure is the peak force over the patch: \(result)")
        #expect(result["verdict"]?.string?.hasPrefix("the metal flows") == true, "560 MPa over steel: \(result["verdict"] ?? "none")")
        #expect(result["hint"] == nil && result["trust"]?.string?.contains("Hertz") == true, "\(result)")
        // A push far longer than the body goes says so, and how far to ask for.
        let long = await strike(push: 0.4)
        let words = (long.result["hint"]?.string ?? "").split(separator: " ")
        let advised = words.firstIndex(of: "about").flatMap { Double(words[$0 + 1]) } ?? 0
        #expect(advised > 0.04 && advised < 0.07, "1.4 times the 0.03-0.04 mm it stopped in, as far as eight steps of 0.05 mm can tell: \(long.result["hint"] ?? "none")")
        // A light one stays under the yield strength.
        let light = await strike(push: 0.02, mass: 0.02, speed: 1)
        #expect(light.result["verdict"]?.string?.hasPrefix("elastic") == true, "\(light.result)")
        // One too short to stop it is refused with the length that would.
        let short = await strike(push: 0.02)
        #expect(short.result["error"]?.string?.contains("takes up only") == true && short.result["error"]?.string?.contains("push by up to") == true, "\(short.result)")
        // Without contacts it is no strike of a study of contacts.
        let bonded = await call([
            "part": "pair", "supports": [["part": "plate", "face": "bottom"]], "impact": ["mass": 0.5, "speed": 2.0],
            "loads": [["region": ["part": "block", "face": "top"], "displacement": [0, 0, -0.08]]],
        ])
        #expect(bonded.result["error"]?.string?.contains("contacts is required") == true, "\(bonded.result)")
        // Of a steel block on an aluminium plate the verdict names the weaker of the two, the steel at 235 MPa.
        let soft: JSONValue = ["id": "soft", "name": "Soft", "material": "aluminium", "features": [["kind": "box", "id": "body", "size": [30, 30, 5]]]]
        let hard: JSONValue = ["id": "hard", "name": "Hard", "material": "steel", "x": "10 mm", "y": "10 mm", "z": "5.01 mm", "features": [["kind": "box", "id": "body", "size": [10, 10, 5]]]]
        let mixed = await tools.call(
            ToolCall(id: "assembleMixed", name: "cad_assemble", arguments: ["id": "mixed", "name": "Mixed", "parts": [soft, hard], "ground": "soft", "mates": []]), turn: UUID())
        #expect(mixed.result["error"] == nil, "\(mixed.result)")
        let onSoft = await call([
            "part": "mixed", "supports": [["part": "soft", "face": "bottom"]], "contacts": [["between": ["hard", "soft"]]],
            "loads": [["region": ["part": "hard", "face": "top"], "displacement": [0, 0, -0.12]]], "impact": ["mass": 0.5, "speed": 2.0], "meshSize": 3,
        ])
        #expect(onSoft.result["verdict"]?.string?.contains("yield strength of hard, 235 MPa") == true, "\(onSoft.result)")
        let said = onSoft.result["verdict"]?.string ?? ""
        let told = said.components(separatedBy: "over the patch, ").last?.split(separator: " ").first.flatMap { Double($0) } ?? 0
        #expect(abs(told - number(onSoft.result["meanPressureMPa"])) < 1, "the verdict quotes the mean pressure in MPa: \(said)")
        // A strike with nothing to move the face is not one.
        let still = await call([
            "part": "pair", "supports": [["part": "plate", "face": "bottom"]], "contacts": [["between": ["block", "plate"]]],
            "loads": [["region": ["part": "block", "face": "top"], "force": [0, 0, -100]]], "impact": ["mass": 0.5, "speed": 2.0], "meshSize": 3,
        ])
        #expect(still.result["error"]?.string?.contains("one load that moves a face") == true, "\(still.result)")
        await builder.stop()
    }

    @Test func whatIsOddAboutAPartsCardIsSaidWithTheAssembly() async throws {
        // The upper block made of a card whose density slipped a unit: the assembly's answer says it, once.
        await stack()
        _ = await tools.call(ToolCall(id: "card", name: "add_component", arguments: ["kind": "material", "name": "Сплав", "values": ["youngs": "70 GPa", "poisson": "0.33", "density": "2.7 kg/m3", "yieldStrength": "250 MPa", "conductivity": "150 W/(m*K)", "expansion": "23 um/(m*K)"]]), turn: UUID())
        let card = try #require(store.graph.components.values.first { $0.kind == "material" })
        _ = await tools.call(
            ToolCall(id: "set", name: "set_parameter", arguments: ["component": "upper", "key": "materialCard", "value": .string(card.id.raw)]), turn: UUID())
        let result = await call(["part": "stack", "supports": held, "loads": pressed, "meshSize": 2.5]).result
        #expect(result["materialNotes"] == ["material Сплав: its stiffness over its density, 2.59e+04 MN·m/kg, is outside 0.1 to 200, where the solids one knows lie: a slipped unit?"], "\(result)")
        await builder.stop()
    }

    @Test func aStackOfSteelAndAluminiumInWetAirIsFlaggedWhereTheyTouch() async throws {
        await stack()
        let result = await call(["part": "stack", "supports": held, "loads": pressed, "environment": ["class": "C4", "years": 10]]).result
        #expect(result["error"] == nil, "\(result)")
        guard case .array(let parts)? = result["life"]?["parts"], parts.count == 2, case .array(let flags)? = result["life"]?["flags"] else {
            Issue.record("no life: \(result)")
            return
        }
        // The steel block's thinnest wall is its 10 mm; the aluminium one pits, and is the less noble where they touch.
        let lower = try #require(parts.first { $0["part"] == "lower" }), upper = try #require(parts.first { $0["part"] == "upper" })
        #expect(abs(number(lower["corrosion"]?["thinnestWallMm"]) - 10) < 0.1, "\(lower)")
        guard case .array(let pits)? = upper["flags"] else {
            Issue.record("no flags: \(upper)")
            return
        }
        #expect(upper["corrosion"] == nil && pits.first?.string?.hasPrefix("aluminium does not thin evenly") == true, "\(upper)")
        #expect(flags.count == 1 && flags.first?.string?.hasPrefix("upper, of aluminium, touches lower, of steel, in C4") == true, "\(flags)")
        await builder.stop()
    }

    @Test func aMistakeNamesThePartsOfTheAssembly() async throws {
        await stack()
        let nowhere = await call(["part": "stack", "supports": [["part": "middle", "face": "bottom"]], "loads": pressed]).result["error"]?.string
        #expect(nowhere == "supports[0].part must name a part of the assembly: one of lower, upper", "\(nowhere ?? "none")")
        let plastic = await call(["part": "stack", "supports": held, "loads": pressed, "plastic": true]).result["error"]?.string
        #expect(plastic == "plastic is for one part: ask it of a part of stack", "\(plastic ?? "none")")
        await builder.stop()
    }
}

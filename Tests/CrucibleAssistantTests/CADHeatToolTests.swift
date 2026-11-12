import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_heat` over a wind-tunnel project; FreeCAD builds the solid and CalculiX solves it, so the suite waits for
/// `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADHeatToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: "cad_heat", arguments: arguments), turn: UUID())
    }

    private func make(_ id: String, material: String? = nil, _ feature: JSONValue) async {
        var part: [String: JSONValue] = ["id": .string(id), "features": [feature]]
        part["material"] = material.map { .string($0) }
        _ = await tools.call(ToolCall(id: "build", name: "cad_build", arguments: ["parts": [.object(part)]]), turn: UUID())
    }

    private static let bar: JSONValue = ["kind": "box", "id": "body", "size": [100, 10, 10]]

    private func held(_ face: String, _ celsius: Double) -> JSONValue { ["region": ["face": .string(face)], "celsius": .number(celsius)] }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    /// How far across a point of the answer is, mm.
    private func across(_ value: JSONValue?) -> Double {
        guard case .array(let point)? = value, point.count == 3 else { return .nan }
        return number(point[0])
    }

    @Test func aBarBetweenTwoTemperaturesIsAnsweredInCelsiusAndIsOfTheMaterialThePartHas() async throws {
        await make("bar", material: "aluminium", Self.bar)
        let outcome = await call(["part": "bar", "held": [held("left", 100), held("right", 20)]])
        let result = outcome.result
        #expect(result["error"] == nil, "\(result)")
        #expect(number(result["hottest"]?["celsius"]) == 100 && number(result["coldest"]?["celsius"]) == 20, "\(result)")
        #expect(across(result["hottest"]?["atMm"]) == 0 && across(result["coldest"]?["atMm"]) == 100, "\(result)")
        #expect(result["stress"]?.string?.contains("nothing holds") == true, "\(result["stress"] ?? "none")")
        #expect(result["material"]?["name"]?.string == "aluminium" && number(result["material"]?["conductivityWmK"]) == 167, "\(result["material"] ?? "none")")
        #expect(number(result["mesh"]?["elements"]) > 1000 && outcome.edits.isEmpty, "the model is not changed")
        await builder.stop()
    }

    @Test func aBarHeldAtBothEndsAndWarmedIsJudgedByTheStressAwayFromTheEnds() async throws {
        await make("bar", Self.bar)
        let warm = ["left", "right", "front", "back", "top", "bottom"].map { held($0, 70) }
        let result = await call(
            ["part": "bar", "material": "steel", "held": .array(warm), "supports": [["face": "left"], ["face": "right"]], "probes": [[50, 5, 5]]]).result
        #expect(result["error"] == nil, "\(result)")
        // 50 K warmer and not let grow: E alpha dT = 210 GPa x 12e-6 x 50 = 126 MPa along the bar, away from its ends.
        guard case .array(let probes)? = result["probes"], probes.count == 1 else {
            Issue.record("no probe: \(result)")
            return
        }
        let middle = number(probes[0]["MPa"])
        #expect(abs(middle - 126) / 126 < 0.05 && number(probes[0]["celsius"]) == 70 && abs(across(probes[0]["atMm"]) - 50) < 2, "\(probes[0])")
        // A face held so that it cannot move does not let the bar widen there either: the stress near it is more than in the middle.
        let away = number(result["stressAwayFromSupports"]?["MPa"])
        #expect(away >= middle && number(result["peakStress"]?["MPa"]) >= away, "\(result)")
        // At 70 C steel keeps all its yield, so the least margin is the yield over the stress away from the ends.
        #expect(abs(number(result["hotStrength"]?["safetyFactor"]) - 235 / away) < 0.01 && number(result["hotStrength"]?["yieldPercent"]) == 100, "\(result)")
        #expect(result["verdict"]?.string?.hasPrefix("holds at its own temperature") == true, "\(result["verdict"] ?? "none")")
        #expect(result["note"]?.string?.contains("EN 1993-1-2") == true && result["safetyFactorAwayFromSupports"] == nil, "\(result)")
        #expect(number(result["material"]?["expansionUmMK"]) == 12 && number(result["movement"]?["largestMm"]) < 0.01, "\(result)")
        await builder.stop()
    }

    @Test func aPartPastItsTableIsGivenNoVerdictAndOneWithoutATableKeepsTheRoomYield() async throws {
        await make("bar", Self.bar)
        func warmed(_ celsius: Double, _ material: String) async -> JSONValue {
            let held = ["left", "right", "front", "back", "top", "bottom"].map { self.held($0, celsius) }
            return await call(["part": "bar", "material": .string(material), "held": .array(held), "supports": [["face": "left"]]]).result
        }
        // 6061-T6 at 600 C: its table ends at 550 C.
        let melted = await warmed(600, "aluminium")
        #expect(melted["verdict"]?.string?.hasPrefix("no verdict: it reaches 600 °C, past the 550 °C") == true, "\(melted["verdict"] ?? "none")")
        // Titanium has no table: the room-temperature yield and the note that it is an upper bound.
        let titanium = await warmed(70, "titanium")
        #expect(titanium["hotStrength"] == nil && titanium["note"]?.string?.contains("room temperature") == true, "\(titanium)")
        await builder.stop()
    }

    @Test func aHotAluminiumBarIsJudgedForCreepAtItsHottest() async throws {
        await make("bar", Self.bar)
        // One end at 150 °C, the other at 20: judged at the hotter.
        let hot: JSONValue = [held("left", 150), held("right", 20)]
        let result = await call(["part": "bar", "material": "aluminium", "held": hot, "environment": ["class": "C2", "years": 10]]).result
        #expect(result["error"] == nil, "\(result)")
        #expect(result["life"]?["environment"]?.string == "C2, unheated or rural, for 10 years at 150 °C", "\(result["life"] ?? "none")")
        guard case .array(let flags)? = result["life"]?["flags"] else {
            Issue.record("no flags: \(result)")
            return
        }
        #expect(flags.count == 2 && flags.last?.string?.hasPrefix("at 150 °C, at or above the 100 °C from which aluminium creeps") == true, "\(flags)")
        let asked = await call(["part": "bar", "material": "aluminium", "held": hot, "environment": ["class": "C2", "years": 10, "celsius": 30]])
        #expect(
            asked.result["error"]?.string == "environment.celsius is for cad_stress: cad_heat judges the part at the hottest temperature it finds", "\(asked.result)")
        await builder.stop()
    }

    @Test func aMistakeIsAnsweredWithItsPlaceAndWhatWouldWork() async throws {
        await make("rod", ["kind": "cylinder", "id": "rod", "radius": 5, "height": 50])
        let nowhere = await call(["part": "rod", "material": "steel", "held": [held("top", 50), held("left", 20)]]).result["error"]?.string
        #expect(nowhere?.hasPrefix("held[1]") == true && nowhere?.contains("no flat face looking left") == true, "\(nowhere ?? "none")")
        let shut = await call(["part": "rod", "material": "steel", "power": 5]).result["error"]?.string
        #expect(shut?.contains("no way out") == true, "\(shut ?? "none")")
        // Air is counted as the call lists it, with a region or without.
        let air: JSONValue = [["coefficient": 10, "celsius": 20], ["region": ["face": "left"], "coefficient": 10, "celsius": 20]]
        let airless = await call(["part": "rod", "material": "steel", "held": [held("top", 50)], "air": air]).result["error"]?.string
        #expect(airless?.hasPrefix("air[1]") == true && airless?.contains("no flat face looking left") == true, "\(airless ?? "none")")
        let notAPart = await call(["part": "tunnel", "material": "steel", "held": [held("top", 50)]]).result["error"]?.string
        #expect(notAPart?.contains("wind_tunnel") == true, "\(notAPart ?? "none")")
        await builder.stop()
    }
}

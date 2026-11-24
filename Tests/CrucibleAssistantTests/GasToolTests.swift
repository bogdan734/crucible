import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `gas_flow`: the perfect gas's relations asked for in the chat, against the tables of NACA Report 1135.
@MainActor @Suite struct GasToolTests {
    private let tools = ToolBox(store: ProjectStore(registry: FlowKinds.registry), presets: ShapePresets.all, library: nil, runner: nil)

    private func ask(_ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "gas_flow", arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aStreamAndItsShocksAreTheTables() async {
        // Mach 2 in air: T0/T 1.8, p0/p 7.824, the tube 1.6875 throats, the Mach wave at 30°, 26.38° turned from Mach 1; a normal shock
        // leaves Mach 0.5774 at 4.5 times the pressure; a wedge of 10° has its shock at 39.31° (83.70° the strong one) and can turn
        // 22.97° at most; a cone of 10° has it at 31.21° and drags 0.1045.
        let state = await ask(["ask": "state", "mach": 2])
        #expect(number(state["totalOverStaticTemperature"]) == 1.8 && number(state["totalOverStaticPressure"]) == 7.824 && number(state["areaOverThroat"]) == 1.688, "\(state)")
        #expect(number(state["machAngleDeg"]) == 30 && number(state["prandtlMeyerDeg"]) == 26.38)
        let shock = await ask(["ask": "normal_shock", "mach": 2])
        #expect(number(shock["machAfter"]) == 0.5774 && number(shock["pressureRatio"]) == 4.5 && number(shock["totalPressureRatio"]) == 0.7209, "\(shock)")
        let wedge = await ask(["ask": "wedge", "mach": 2, "deflectionDeg": 10]), strong = await ask(["ask": "wedge", "mach": 2, "deflectionDeg": 10, "strong": true])
        #expect(number(wedge["shockAngleDeg"]) == 39.31 && number(wedge["pressureRatio"]) == 1.707 && number(wedge["largestDeflectionDeg"]) == 22.97, "\(wedge)")
        #expect(number(strong["shockAngleDeg"]) == 83.7 && number(strong["machAfter"]) < 1)
        let cone = await ask(["ask": "cone", "mach": 2, "halfAngleDeg": 10])
        #expect(number(cone["shockAngleDeg"]) == 31.21 && number(cone["surfacePressureRatio"]) == 1.293 && number(cone["pressureDragCoefficient"]) == 0.1045, "\(cone)")
        #expect(number(cone["bluntestConeDeg"]) == 40.69 && number(cone["surfaceMach"]) == 1.834)
        // Still air has no Mach wave and no throat; a stream slower than sound has its throat ahead but no Mach wave.
        let still = await ask(["ask": "state", "mach": 0]), slow = await ask(["ask": "state", "mach": 0.5])
        #expect(still["areaOverThroat"] == nil && still["machAngleDeg"] == nil && number(still["totalOverStaticPressure"]) == 1)
        #expect(number(slow["areaOverThroat"]) == 1.34 && slow["machAngleDeg"] == nil && slow["prandtlMeyerDeg"] == nil, "\(slow)")
    }

    @Test func aCornerAndANozzleAreWorkedOut() async {
        // Mach 2 turned 10° away: 26.38° + 10° is the angle of Mach 2.385, at 0.548 of the pressure. A tube of two throats is at
        // Mach 2.197 beyond the throat and 0.3059 before it. A nozzle of two throats with 0.7 of the tank's pressure behind it has a
        // shock at 1.510 throats; with 0.05 it flows as drawn and the jet spreads.
        let fan = await ask(["ask": "expansion", "mach": 2, "turnDeg": 10])
        #expect(number(fan["machAfter"]) == 2.385 && number(fan["pressureRatio"]) == 0.548, "\(fan)")
        let (beyond, before) = (await ask(["ask": "area", "areaRatio": 2]), await ask(["ask": "area", "areaRatio": 2, "supersonic": false]))
        #expect(number(beyond["mach"]) == 2.197 && number(before["mach"]) == 0.3059, "\(beyond) \(before)")
        let shocked = await ask(["ask": "nozzle", "areaRatio": 2, "backPressureRatio": 0.7])
        #expect(shocked["regime"]?.string == "shockInside" && number(shocked["shock"]?["areaOverThroat"]) == 1.51 && number(shocked["exitMach"]) == 0.4067, "\(shocked)")
        #expect(number(shocked["criticalPressureRatios"]?["choked"]) == 0.9372 && number(shocked["flowFunction"]) == 0.6847)
        let drawn = await ask(["ask": "nozzle", "areaRatio": 2, "backPressureRatio": 0.05])
        #expect(drawn["regime"]?.string == "underexpanded" && drawn["shock"] == nil && number(drawn["exitMach"]) == 2.197)
        // Helium, γ 5/3: a normal shock at Mach 2 raises the pressure 4.75 times.
        #expect(number(await ask(["ask": "normal_shock", "mach": 2, "gamma": 1.6667])["pressureRatio"]) == 4.75)
    }

    @Test func whatCannotBeIsSaid() async {
        #expect(await ask(["ask": "wedge", "mach": 2, "deflectionDeg": 25])["error"]?.string == "at Mach 2 a shock turns the stream 22.97° at most: at 25° it stands off the body")
        #expect(await ask(["ask": "normal_shock", "mach": 0.8])["error"]?.string == "a shock stands only in a stream faster than sound: Mach 0.8")
        #expect(await ask(["ask": "cone", "mach": 2])["error"]?.string == "halfAngleDeg is needed for this ask")
        #expect(await ask(["ask": "magic", "mach": 2])["error"]?.string == "ask is state, normal_shock, wedge, cone, expansion, area or nozzle")
        #expect(await ask(["ask": "state", "mach": 2, "gamma": 1])["error"]?.string == "gamma lies between 1 and 2: 1.4 for air, 1.67 for helium")
        #expect(await ask(["ask": "expansion", "mach": 0.5, "turnDeg": 10])["error"]?.string == "a fan turns a stream at Mach 1 or more away by 0° or more")
    }
}

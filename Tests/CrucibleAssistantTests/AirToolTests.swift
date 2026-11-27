import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `air_mover`: what a propeller's disk, a fan in a duct, a round jet and the wind over the ground do, asked for in the chat.
@MainActor @Suite struct AirToolTests {
    private let tools = ToolBox(store: ProjectStore(registry: FlowKinds.registry), presets: ShapePresets.all, library: nil, runner: nil)

    private func ask(_ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "air_mover", arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aDiskPushesTheAirAsMomentumTheorySays() async {
        // A propeller of 250 mm pushing 5 N in still air at sea level: √(T / 2ρA) = 6.448 m/s through it and twice that behind,
        // 101.9 Pa across it, 32.24 W into the air, 0.3165 m³/s, and a wake of 177 mm.
        let hover = await ask(["ask": "disk", "thrustN": 5, "diameterM": 0.25])
        #expect(number(hover["throughMs"]) == 6.448 && number(hover["wakeMs"]) == 12.9 && number(hover["pressurePa"]) == 101.9, "\(hover)")
        #expect(number(hover["powerW"]) == 32.24 && number(hover["flowM3s"]) == 0.3165 && number(hover["wakeDiameterM"]) == 0.1768)
        // In a stream of 10 m/s the same thrust adds less speed: 13.16 m/s through, 16.32 behind, 65.8 W.
        let stream = await ask(["ask": "disk", "thrustN": 5, "diameterM": 0.25, "speedMs": 10])
        #expect(number(stream["throughMs"]) == 13.16 && number(stream["wakeMs"]) == 16.32 && number(stream["powerW"]) == 65.8, "\(stream)")
        #expect(number(stream["flowM3s"]) == 0.646 && number(stream["wakeDiameterM"]) == 0.2245 && number(stream["pressurePa"]) == 101.9)
        // In thinner air the same thrust needs more speed.
        #expect(number(await ask(["ask": "disk", "thrustN": 5, "diameterM": 0.25, "densityKgM3": 0.6125])["throughMs"]) == 9.119)
    }

    @Test func aFanSettlesInItsDuct() async {
        // A fan of 108 m³/h and 30 Pa in a duct of 120 mm that loses the one dynamic pressure the air leaves with: 95.79 m³/h at
        // 3.391 Pa, 2.353 m/s in the duct. Five dynamic pressures: 72.78 m³/h at 9.785 Pa. The same curve told in points.
        let open = await ask(["ask": "fan_point", "freeFlowM3h": 108, "shutOffPa": 30, "ductDiameterM": 0.12])
        #expect(number(open["flowM3h"]) == 95.79 && number(open["flowM3s"]) == 0.02661 && number(open["pressurePa"]) == 3.391 && number(open["ductSpeedMs"]) == 2.353, "\(open)")
        let tight = await ask(["ask": "fan_point", "freeFlowM3h": 108, "shutOffPa": 30, "ductDiameterM": 0.12, "lossCoefficient": 5])
        #expect(number(tight["flowM3h"]) == 72.78 && number(tight["pressurePa"]) == 9.785 && number(tight["ductSpeedMs"]) == 1.787, "\(tight)")
        let curved = await ask(["ask": "fan_point", "curve": "0 30; 108 0", "ductDiameterM": 0.12, "lossCoefficient": 5])
        #expect(curved == tight)
    }

    @Test func aJetAndTheWindAreToldByTheirLaws() async {
        // A nozzle of 0.1 m at 20 m/s: 2 m away the axis has 5.8 m/s and the jet is 0.188 m to its half speed; its core is 0.58 m.
        let jet = await ask(["ask": "jet", "diameterM": 0.1, "speedMs": 20, "distanceM": 2])
        #expect(number(jet["axisSpeedMs"]) == 5.8 && number(jet["halfWidthM"]) == 0.188 && number(jet["coreLengthM"]) == 0.58, "\(jet)")
        #expect(number(await ask(["ask": "jet", "diameterM": 0.1, "speedMs": 20, "distanceM": 0.3])["axisSpeedMs"]) == 20)
        // 8 m/s at 10 m over grass: 5.801 m/s at 2 m and 10.21 m/s at 50 m, the friction velocity 0.5506 m/s; over a town of
        // roughness 1 m, measured at 20 m, 2.848 m/s at 2 m.
        let low = await ask(["ask": "wind", "speedMs": 8, "atM": 2]), high = await ask(["ask": "wind", "speedMs": 8, "atM": 50])
        #expect(number(low["speedMs"]) == 5.801 && number(low["frictionSpeedMs"]) == 0.5506 && number(high["speedMs"]) == 10.21, "\(low) \(high)")
        #expect(number(await ask(["ask": "wind", "speedMs": 8, "heightM": 20, "roughnessM": 1, "atM": 2])["speedMs"]) == 2.887)
    }

    @Test func whatCannotBeIsSaid() async {
        #expect(await ask(["ask": "magic"])["error"]?.string == "ask is disk, fan_point, jet or wind")
        #expect(await ask(["ask": "disk", "diameterM": 0.25])["error"]?.string == "thrustN is needed for this ask")
        #expect(await ask(["ask": "disk", "thrustN": 5, "diameterM": 0])["error"]?.string == "diameterM is above 0")
        #expect(await ask(["ask": "disk", "thrustN": 5, "diameterM": 0.25, "speedMs": -1])["error"]?.string == "speedMs is the air coming at the disk: 0 or more")
        #expect(await ask(["ask": "disk", "thrustN": 5, "diameterM": 0.25, "densityKgM3": 0])["error"]?.string == "densityKgM3 is above 0")
        #expect(await ask(["ask": "fan_point", "freeFlowM3h": 108, "ductDiameterM": 0.12])["error"]?.string == "shutOffPa is needed for this ask")
        #expect(await ask(["ask": "fan_point", "curve": "0 30", "ductDiameterM": 0.12])["error"]?.string == "a fan's curve needs two points or more, it has 1")
        #expect(await ask(["ask": "fan_point", "curve": "nonsense", "ductDiameterM": 0.12])["error"]?.string == "a fan's curve is pairs of a flow in m3/h and a pressure in Pa, as \"0 30; 54 20; 108 0\": nonsense")
        #expect(await ask(["ask": "fan_point", "curve": "36 20; 72 10", "ductDiameterM": 0.12, "lossCoefficient": 0.01])["error"]?.string == "the duct lets the fan past 0.02 m3/s, where its curve ends")
        #expect(await ask(["ask": "fan_point", "freeFlowM3h": 108, "shutOffPa": 30, "ductDiameterM": 0.12, "lossCoefficient": -1])["error"]?.string == "lossCoefficient is 0 or more")
        #expect(await ask(["ask": "jet", "diameterM": 0.1, "speedMs": 20, "distanceM": -1])["error"]?.string == "distanceM is from the nozzle on: 0 or more")
        #expect(await ask(["ask": "wind", "speedMs": 8, "atM": 2, "roughnessM": 0])["error"]?.string == "heightM and roughnessM are above 0")
        #expect(await ask(["ask": "wind", "speedMs": 8, "atM": -2])["error"]?.string == "atM is a height above the ground: 0 or more")
    }
}

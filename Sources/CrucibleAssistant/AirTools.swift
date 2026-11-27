import CrucibleCore
import CrucibleFlow
import Foundation

/// The tool that answers by formulas what moves the air: a propeller's or a fan's disk, a fan in a duct, a round jet, the wind over
/// the ground.
extension ToolBox {
    static let airMoverTool = Tool(
        spec: ToolSpec(
            name: "air_mover",
            description: """
                What moves the air, by formulas, for a question asked in words; nothing is run and the model is not touched. ask: \
                disk (a propeller or a fan as a disk, by momentum theory: thrustN, diameterM, speedMs of the air coming at it, 0 or \
                left out in still air: the speed through the disk and far behind it, the pressure across it, the power it gives \
                the air, the wake's diameter), fan_point (where a fan settles in a duct: its passport's freeFlowM3h and shutOffPa, \
                or its curve as "m3/h Pa; m3/h Pa" pairs; ductDiameterM; lossCoefficient, the duct's loss in dynamic pressures of \
                its air, 1 for a plain open end when left out: the flow, the pressure and the air's speed in the duct), jet (a \
                round jet into still air: diameterM, speedMs, distanceM from the nozzle: the axis speed and the half-width there, \
                by measurement), wind (the wind over level ground, which grows with the logarithm of the height: speedMs measured \
                at heightM, 10 when left out, over roughnessM, 0.03 for grass when left out, and atM: the speed there). \
                densityKgM3: 1.225, air at sea level, when left out.
                """,
            parameters: schema(
                ["ask": "disk, fan_point, jet or wind"], required: ["ask"],
                extra: [
                    "thrustN": ["type": "number", "description": "disk: its thrust"],
                    "diameterM": ["type": "number", "description": "disk or jet: the disk's or the nozzle's diameter"],
                    "speedMs": ["type": "number", "description": "disk: the air coming at it; jet: at the nozzle; wind: at heightM"],
                    "densityKgM3": ["type": "number", "description": "the air's density; 1.225 when left out"],
                    "freeFlowM3h": ["type": "number", "description": "fan_point: the fan's flow with nothing in its way"],
                    "shutOffPa": ["type": "number", "description": "fan_point: the pressure the fan holds shut off"],
                    "curve": ["type": "string", "description": "fan_point: the fan's curve, as \"0 30; 54 20; 108 0\" (m3/h Pa)"],
                    "ductDiameterM": ["type": "number", "description": "fan_point: the duct's diameter"],
                    "lossCoefficient": ["type": "number", "description": "fan_point: dynamic pressures the duct loses; 1 when left out"],
                    "distanceM": ["type": "number", "description": "jet: how far from the nozzle"],
                    "heightM": ["type": "number", "description": "wind: where its speed was measured; 10 when left out"],
                    "roughnessM": ["type": "number", "description": "wind: the ground's roughness length; 0.03 when left out"],
                    "atM": ["type": "number", "description": "wind: the height asked about"],
                ]))
    ) { _, arguments, _ in
        try airMover(arguments)
    }

    static func airMover(_ arguments: JSONValue) throws -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        func number(_ key: String) throws -> Double {
            guard let value = arguments[key]?.number else { throw Failure("\(key) is needed for this ask") }
            return value
        }
        func above(_ key: String) throws -> Double {
            let value = try number(key)
            guard value > 0 else { throw Failure("\(key) is above 0") }
            return value
        }
        let density = arguments["densityKgM3"]?.number ?? 1.225
        guard density > 0 else { throw Failure("densityKgM3 is above 0") }
        switch arguments["ask"]?.string {
        case "disk":
            let diameter = try above("diameterM"), speed = arguments["speedMs"]?.number ?? 0
            guard speed >= 0 else { throw Failure("speedMs is the air coming at the disk: 0 or more") }
            let disk = ActuatorDisk(thrust: try above("thrustN"), area: .pi * diameter * diameter / 4, density: density, speed: speed)
            return [
                "throughMs": rounded(disk.through), "wakeMs": rounded(disk.wake), "pressurePa": rounded(disk.pressureJump), "powerW": rounded(disk.power),
                "flowM3s": rounded(disk.through * disk.area), "wakeDiameterM": rounded((4 * disk.wakeArea / .pi).squareRoot()),
            ]
        case "fan_point":
            let diameter = try above("ductDiameterM"), loss = arguments["lossCoefficient"]?.number ?? 1
            guard loss >= 0 else { throw Failure("lossCoefficient is 0 or more") }
            // What a curve or a duct cannot be, the curve's own words say.
            let curve = try arguments["curve"]?.string.map { try FanCurve(points: try FanKinds.points($0)) }
                ?? FanCurve.linear(freeFlow: try number("freeFlowM3h") / 3600, shutOff: try number("shutOffPa"))
            let area = Double.pi * diameter * diameter / 4, point = try curve.operatingPoint(loss: loss, area: area, density: density)
            return ["flowM3h": rounded(point.flow * 3600), "flowM3s": rounded(point.flow), "pressurePa": rounded(point.pressure), "ductSpeedMs": rounded(point.flow / area)]
        case "jet":
            let jet = RoundJet(diameter: try above("diameterM"), speed: try above("speedMs")), distance = try number("distanceM")
            guard distance >= 0 else { throw Failure("distanceM is from the nozzle on: 0 or more") }
            return [
                "axisSpeedMs": rounded(jet.axisSpeed(at: distance)), "halfWidthM": rounded(jet.halfWidth(at: distance)),
                "coreLengthM": rounded(RoundJet.decay * jet.diameter),
            ]
        case "wind":
            let wind = WindProfile(speed: try above("speedMs"), height: arguments["heightM"]?.number ?? 10, roughness: arguments["roughnessM"]?.number ?? 0.03)
            guard wind.height > 0, wind.roughness > 0 else { throw Failure("heightM and roughnessM are above 0") }
            let at = try number("atM")
            guard at >= 0 else { throw Failure("atM is a height above the ground: 0 or more") }
            return ["speedMs": rounded(wind.speed(at: at)), "frictionSpeedMs": rounded(wind.friction)]
        default:
            throw Failure("ask is disk, fan_point, jet or wind")
        }
    }
}

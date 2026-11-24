import CrucibleCore
import CrucibleGas
import Foundation

/// The tool that answers what a perfect gas does at a Mach number: its state, its shocks, its fans, its nozzle.
extension ToolBox {
    static let gasFlowTool = Tool(
        spec: ToolSpec(
            name: "gas_flow",
            description: """
                The exact relations of a perfect gas in steady flow (NACA Report 1135), for a supersonic question asked in words. ask: \
                state (what mach says: the gas at rest over the gas as it flows T0/T, p0/p, rho0/rho, the stream tube's area over its \
                throat's, the Mach wave's angle and the angle turned from Mach 1), normal_shock (mach), wedge (mach, deflectionDeg: \
                the oblique shock's angle and the gas behind it; strong: true for the strong shock), cone (mach, halfAngleDeg: Taylor \
                and Maccoll's cone, its shock's angle, its surface's pressure and Mach number, its pressure drag coefficient), \
                expansion (mach, turnDeg: the Mach number and pressure after turning away round a corner), area (areaRatio, \
                supersonic: the Mach number where the tube is that many throats), nozzle (areaRatio of exit to throat, \
                backPressureRatio of the pressure behind to the tank's: what flows in a Laval nozzle, where its shock stands, the \
                three pressures that part its flows). gamma: 1.4, air, when left out. Angles in degrees; pressures as ratios.
                """,
            parameters: schema(
                ["ask": "state, normal_shock, wedge, cone, expansion, area or nozzle"], required: ["ask"],
                extra: [
                    "mach": ["type": "number", "description": "the stream's Mach number"],
                    "gamma": ["type": "number", "description": "ratio of heats; 1.4 when left out"],
                    "deflectionDeg": ["type": "number", "description": "wedge: the angle the stream is turned through"],
                    "strong": ["type": "boolean", "description": "wedge: the strong shock rather than the weak"],
                    "halfAngleDeg": ["type": "number", "description": "cone: its half angle"],
                    "turnDeg": ["type": "number", "description": "expansion: the angle turned away"],
                    "areaRatio": ["type": "number", "description": "area or nozzle: area over the throat's"],
                    "supersonic": ["type": "boolean", "description": "area: beyond the throat rather than before it"],
                    "backPressureRatio": ["type": "number", "description": "nozzle: pressure behind over the tank's"],
                ]))
    ) { _, arguments, _ in
        try gasFlow(arguments)
    }

    static func gasFlow(_ arguments: JSONValue) throws -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        func degrees(_ radians: Double) -> JSONValue { rounded(radians * 180 / .pi) }
        func number(_ key: String) throws -> Double {
            guard let value = arguments[key]?.number else { throw Failure("\(key) is needed for this ask") }
            return value
        }
        let gamma = arguments["gamma"]?.number ?? 1.4
        guard gamma > 1, gamma < 2 else { throw Failure("gamma lies between 1 and 2: 1.4 for air, 1.67 for helium") }
        func jump(_ jump: GasDynamics.Jump) -> [String: JSONValue] {
            [
                "machAfter": rounded(jump.machAfter), "pressureRatio": rounded(jump.pressure), "densityRatio": rounded(jump.density),
                "temperatureRatio": rounded(jump.temperature), "totalPressureRatio": rounded(jump.totalPressure),
            ]
        }
        do {
            switch arguments["ask"]?.string {
            case "state":
                let mach = try number("mach"), still = GasDynamics.stagnation(mach: mach, gamma: gamma)
                var fields: [String: JSONValue] = [
                    "totalOverStaticTemperature": rounded(still.temperature), "totalOverStaticPressure": rounded(still.pressure),
                    "totalOverStaticDensity": rounded(still.density),
                ]
                if mach > 0 { fields["areaOverThroat"] = rounded(GasDynamics.areaRatio(mach: mach, gamma: gamma)) }
                if mach >= 1 {
                    fields["machAngleDeg"] = degrees(asin(1 / mach))
                    fields["prandtlMeyerDeg"] = degrees(GasDynamics.prandtlMeyer(mach: mach, gamma: gamma))
                }
                return .object(fields)
            case "normal_shock":
                return .object(jump(try GasDynamics.normalShock(mach: try number("mach"), gamma: gamma)))
            case "wedge":
                let mach = try number("mach"), turn = try number("deflectionDeg") * .pi / 180
                let shock = try GasDynamics.obliqueShock(mach: mach, deflection: turn, gamma: gamma, strong: arguments["strong"] == .bool(true))
                var fields = jump(shock.jump)
                fields["shockAngleDeg"] = degrees(shock.angle)
                fields["largestDeflectionDeg"] = degrees(GasDynamics.largestDeflection(mach: mach, gamma: gamma).deflection)
                return .object(fields)
            case "cone":
                let mach = try number("mach"), cone = try GasDynamics.cone(mach: mach, halfAngle: try number("halfAngleDeg") * .pi / 180, gamma: gamma)
                return [
                    "shockAngleDeg": degrees(cone.shockAngle), "surfacePressureRatio": rounded(cone.surfacePressure), "surfaceMach": rounded(cone.surfaceMach),
                    "pressureDragCoefficient": rounded((cone.surfacePressure - 1) / (gamma / 2 * mach * mach)),
                    "bluntestConeDeg": degrees(GasDynamics.largestCone(mach: mach, gamma: gamma).halfAngle),
                ]
            case "expansion":
                let mach = try number("mach"), turn = try number("turnDeg") * .pi / 180
                guard mach >= 1, turn >= 0 else { throw Failure("a fan turns a stream at Mach 1 or more away by 0° or more") }
                let after = try GasDynamics.mach(prandtlMeyer: GasDynamics.prandtlMeyer(mach: mach, gamma: gamma) + turn, gamma: gamma)
                let pressure = GasDynamics.stagnation(mach: mach, gamma: gamma).pressure / GasDynamics.stagnation(mach: after, gamma: gamma).pressure
                return ["machAfter": rounded(after), "pressureRatio": rounded(pressure)]
            case "area":
                return ["mach": rounded(try GasDynamics.mach(areaRatio: try number("areaRatio"), gamma: gamma, supersonic: arguments["supersonic"] != .bool(false)))]
            case "nozzle":
                let nozzle = try GasNozzle.flow(areaRatio: try number("areaRatio"), backPressure: try number("backPressureRatio"), gamma: gamma)
                var fields: [String: JSONValue] = [
                    "regime": .string(nozzle.regime.rawValue), "exitMach": rounded(nozzle.exitMach), "exitPressureRatio": rounded(nozzle.exitPressure),
                    "flowFunction": rounded(nozzle.flowFunction),
                    "criticalPressureRatios": ["choked": rounded(nozzle.criticals.choked), "shockAtExit": rounded(nozzle.criticals.shockAtExit), "design": rounded(nozzle.criticals.design)],
                ]
                if let shock = nozzle.shock { fields["shock"] = ["machAhead": rounded(shock.mach), "areaOverThroat": rounded(shock.areaRatio)] }
                return .object(fields)
            default:
                throw Failure("ask is state, normal_shock, wedge, cone, expansion, area or nozzle")
            }
        } catch let problem as GasDynamics.Problem {
            throw Failure(problem.description)
        }
    }
}

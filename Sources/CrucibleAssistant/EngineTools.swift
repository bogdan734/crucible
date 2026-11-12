import CrucibleChem
import CrucibleCore
import CrucibleEngine
import Foundation

/// The tools that run an engine on the bench and say what a fuel is.
extension ToolBox {
    static var engineTools: [Tool] { [engineBenchTool, fuelPropertiesTool] }

    /// A head's cooling gallery and the wall in front of it, as the bench's answer states them.
    static let gallerySpeed = 1.5, galleryDiameter = 0.010, wallThickness = 0.008, wallConductivity = 150.0

    static let engineBenchTool = Tool(
        spec: ToolSpec(
            name: "engine_bench",
            description: """
                Run an engine on the bench: one zone of gas in each cylinder, burnt to chemical equilibrium, breathing through its \
                valves, losing heat to its walls and work to friction, in under a second. engine: id of an engine component; left \
                out, the first engine. speeds: the rpm to run; left out, 25 from its lowest bench speed to its redline. To try \
                another fuel, set the engine's fuel (a preset: 92, 95, 98, 100, E10, E85, diesel, winter diesel, CNG, LPG, \
                hydrogen, methanol, ethanol) or put a fuel component of one's own under it, then run it again; delivery port or \
                direct says whether the fuel goes in with the air or into the shut cylinder.
                The answer: peak torque and peak power and where; each speed's torque, power, brake specific fuel consumption, \
                brake mean pressure, efficiency, filling, residual gas and peak cylinder pressure; warnings past the limits; the \
                fuel and the ways it reaches the result (the air it needs, its heat, the energy in a kilogram of mixture, the air \
                its gas takes the place of at the port, the most its evaporation cools the charge, its ratings); the balance at the \
                redline and the firing intervals; the loads its hardest point hands the parts (the peak cylinder pressure for \
                cad_stress with cycle, the gas's mean film and temperature for cad_heat); the coolant (where it freezes and boils, \
                its film, the wall temperature it leads to); and what the fuel does to the engine that is flagged, not computed. The spark is set for \
                best torque, half the charge burnt 8° after the top, and put back as far as it takes for the end gas not to \
                knock at the fuel's octane number (knock and sparkRetardDeg say where and how far): a poorer petrol costs torque \
                where the spark has to go later. The model is not changed.
                """,
            parameters: schema(
                ["engine": "id of an engine component; the first engine when left out"], required: [],
                extra: ["speeds": ["type": "array", "description": "rpm to run", "items": ["type": "number"]]]))
    ) { box, arguments, _ in
        try await box.engineBench(arguments)
    }

    static let fuelPropertiesTool = Tool(
        spec: ToolSpec(
            name: "fuel_properties",
            description: """
                What a fuel is, worked out from its make-up: the air it needs, its lower heating value, the CO2 it makes, the energy \
                in a kilogram of mixture, its density as a liquid, the air its gas takes the place of at the port, the most its \
                evaporation cools the charge. fuel: a preset (92, 95, 98, 100, E10, E85, diesel, winter diesel, CNG, LPG, hydrogen, \
                methanol, ethanol); or parts: [{substance, share}] of the table (isooctane, n-heptane, toluene, ethanol, methanol, \
                methane, ethane, propane, butane, hydrogen, kerosene, ammonia …) with basis mass, volume or mole and state liquid \
                or gas. lambda: the air over what burning needs, 1 if left out. Octane and cetane numbers are measured, never \
                computed: a preset's are typed with their source, a blend of one's own has none until they are typed on its fuel \
                component.
                """,
            parameters: schema(
                ["fuel": "a fuel preset", "basis": "mass, volume or mole", "state": "liquid or gas"], required: [],
                extra: [
                    "parts": ["type": "array", "description": "[{substance, share}] for a fuel of one's own", "items": ["type": "object"]],
                    "lambda": ["type": "number", "description": "excess air ratio, 1 if left out"],
                ]))
    ) { box, arguments, _ in
        try box.fuelProperties(arguments)
    }

    private func engineBench(_ arguments: JSONValue) async throws -> JSONValue {
        let engine: Component
        if arguments["engine"]?.string != nil {
            engine = try component(arguments, "engine")
        } else if let first = store.graph.components.values.filter({ $0.kind == EngineKinds.engine.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            engine = first
        } else {
            throw Failure("there is no engine: add one with load_preset (\(EnginePresets.all.map(\.id).joined(separator: ", "))) or add_component kind engine")
        }
        let setup: EngineKinds.Bench
        do { setup = try EngineKinds.bench(of: engine.id, in: store.graph, registry: store.registry) } catch { throw Failure("\(error)") }
        var speeds = setup.speeds
        if case .array(let given)? = arguments["speeds"] {
            speeds = try given.map { value in
                guard let rpm = value.number, rpm > 0 else { throw Failure("speeds must be positive numbers of rpm") }
                return rpm
            }
        }
        report("Гоняю «\(engine.name)» на стенде: \(speeds.count) точек")
        let (spec, fuel) = (setup.spec, setup.fuel)
        let points: [EnginePoint]
        do { points = try await Task.detached { try EngineBench.sweep(spec, fuel: fuel, speeds: speeds) }.value } catch { throw Failure("the bench stopped: \(error)") }
        guard let strongest = points.max(by: { $0.torque < $1.torque }), let mightiest = points.max(by: { $0.power < $1.power }) else {
            throw Failure("no speed to run")
        }
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        let rows: [JSONValue] = points.map { point in
            [
                "rpm": rounded(point.rpm), "torqueNm": rounded(point.torque), "powerKW": rounded(point.power / 1000),
                "bsfcGkWh": rounded(point.specificConsumption * 3.6e9), "bmepBar": rounded(point.bmep / 1e5),
                "efficiencyPercent": rounded(point.efficiency * 100), "fillingPercent": rounded(point.volumetricEfficiency * 100),
                "residualPercent": rounded(point.residual * 100), "peakPressureBar": rounded(point.peakPressure / 1e5),
                "sparkRetardDeg": rounded(point.sparkRetard * 180 / .pi),
            ]
        }
        var warnings: [String] = []
        for point in points {
            for warning in point.warnings where !warnings.contains(where: { $0.hasSuffix(warning) }) {
                warnings.append(String(format: "from %.0f rpm: ", point.rpm) + warning)
            }
        }
        let hardest = points.max { $0.peakPressure < $1.peakPressure } ?? strongest
        let celsius = { (kelvin: Double) in rounded(kelvin - 273.15) }
        var coolant: [String: JSONValue]
        do {
            // A cooling gallery of 10 mm at 1.5 m/s behind an aluminium wall of 8 mm: what a head is like, said in the answer.
            let (film, _) = try setup.coolant.filmCoefficient(speed: Self.gallerySpeed, diameter: Self.galleryDiameter, temperature: setup.coolantTemperature)
            let (wall, flux) = EngineWear.wallTemperature(
                gasFilm: hardest.gasFilm, gasTemperature: hardest.gasTemperature, coolantFilm: film, coolantTemperature: setup.coolantTemperature,
                thickness: Self.wallThickness, conductivity: Self.wallConductivity)
            coolant = [
                "glycol": .string(setup.coolant.share > 0 ? setup.coolant.glycol.rawValue : "none"), "sharePercent": rounded(setup.coolant.share * 100),
                "freezesCelsius": celsius(try setup.coolant.freezing()), "boilsCelsius": celsius(try setup.coolant.boiling()),
                "filmWm2K": rounded(film), "wallCelsius": celsius(wall), "heatFluxKWm2": rounded(flux / 1000),
                "assumptions": .string("a gallery of 10 mm at 1.5 m/s behind an aluminium wall of 8 mm, 150 W/(m K); the coolant's viscosity at its temperature, its other properties at 25 °C; boiling at one atmosphere, a pressure cap raises it"),
            ]
            if abs(wall - spec.wallTemperature) > 20 {
                coolant["note"] = .string(
                    String(format: "the cycle took the walls at %.0f °C; with this coolant they come out at %.0f °C: set wallTemperature to agree", spec.wallTemperature - 273.15, wall - 273.15))
            }
        } catch {
            coolant = ["error": .string("\(error)")]
        }
        let redline = speeds.max() ?? strongest.rpm
        let balance = EngineBalance(layout: setup.layout, geometry: spec.geometry, reciprocatingMass: setup.reciprocatingMass, rpm: redline)
        let firings = setup.layout.firingAngles().sorted()
        let intervals = zip(firings, firings.dropFirst() + [(firings.first ?? 0) + 4 * .pi]).map { rounded(($1 - $0) * 180 / .pi) }
        return [
            "engine": [
                "id": .string(engine.id.raw), "name": .string(engine.name), "displacementL": rounded(spec.geometry.displacement * Double(spec.cylinders) * 1000),
                "cylinders": .number(Double(spec.cylinders)), "layout": .string(setup.layout.kind.rawValue), "delivery": .string(spec.delivery.rawValue),
            ],
            "peaks": [
                "torqueNm": rounded(strongest.torque), "torqueAtRpm": rounded(strongest.rpm), "powerKW": rounded(mightiest.power / 1000),
                "powerAtRpm": rounded(mightiest.rpm),
            ],
            "points": .array(rows), "warnings": .array(warnings.map { .string($0) }),
            "fuel": try Self.fuelAnswer(fuel, lambda: spec.lambda),
            "balance": [
                "atRpm": rounded(redline), "primaryForceN": rounded(balance.primaryForce), "secondaryForceN": rounded(balance.secondaryForce),
                "primaryMomentNm": rounded(balance.primaryMoment), "secondaryMomentNm": rounded(balance.secondaryMoment),
            ],
            "firingIntervalsDeg": .array(intervals),
            "partLoads": [
                "atRpm": rounded(hardest.rpm), "peakCylinderPressureMPa": rounded(hardest.peakPressure / 1e6),
                "pistonCrown": .string(
                    String(format: "cad_stress with loads [{region: the crown, pressure: %.3g}] and cycle {ratio: 0}: the pressure rises from about 0 to its peak every cycle", hardest.peakPressure / 1e6)),
                "gasSide": ["coefficientWm2K": rounded(hardest.gasFilm), "celsius": celsius(hardest.gasTemperature)],
                "cadHeat": .string(
                    String(format: "cad_heat with air [{region: the faces the gas touches, coefficient: %.3g, celsius: %.4g}], the cycle's mean", hardest.gasFilm, hardest.gasTemperature - 273.15)),
            ],
            "coolant": .object(coolant),
            "flagged": .array(EngineWear.flags(for: fuel).map { .string($0) }),
            "knock": .string(Self.knockWords(points, fuel: fuel)),
            "note": .string(
                "one zone, Wiebe burning, Woschni's heat loss, Chen and Flynn's friction; valve discharge, burn duration and friction fitted on "
                    + "three engines' passports, the bench within 10 % of six; knock by Livengood and Wu over Douaud and Eyzat's delay of the "
                    + "unburnt gas, a correlation fitted to other engines: its limit is an estimate"),
        ]
    }

    /// Where knock put the spark back, in words.
    static func knockWords(_ points: [EnginePoint], fuel: ChemFuel) -> String {
        let limited = points.filter(\.knockLimited)
        guard let worst = limited.max(by: { $0.sparkRetard < $1.sparkRetard }) else {
            return "knock does not limit the spark at these speeds on \(fuel.name)"
        }
        return String(
            format: "knock on %@ puts the spark back from best torque at %d of %d speeds, by up to %.0f° at %.0f rpm, and costs torque there",
            fuel.name, limited.count, points.count, worst.sparkRetard * 180 / .pi, worst.rpm)
    }

    private func fuelProperties(_ arguments: JSONValue) throws -> JSONValue {
        let lambda = arguments["lambda"]?.number ?? 1
        guard lambda > 0 else { throw Failure("lambda must be above 0") }
        if let name = arguments["fuel"]?.string {
            guard let fuel = ChemFuels.named(name) else {
                throw Failure("no fuel preset \(name); the presets are \(ChemFuels.all.map(\.name).joined(separator: ", ")), or give parts")
            }
            return try Self.fuelAnswer(fuel, lambda: lambda)
        }
        guard case .array(let given)? = arguments["parts"], !given.isEmpty else { throw Failure("give fuel, a preset, or parts: [{substance, share}]") }
        var parts: [(ChemSubstance, Double)] = []
        for (index, part) in given.enumerated() {
            guard let name = part["substance"]?.string, let substance = ChemSubstances.named(name) else {
                throw Failure("parts[\(index)].substance must be one of the table: \(ChemSubstances.all.map { $0.aliases.first ?? $0.name }.joined(separator: ", "))")
            }
            guard let share = part["share"]?.number, share > 0 else { throw Failure("parts[\(index)].share must be a number above 0") }
            parts.append((substance, share))
        }
        guard let basis = ChemMixture.Basis(rawValue: arguments["basis"]?.string ?? "mass") else { throw Failure("basis is mass, volume or mole") }
        guard let state = ChemFuel.State(rawValue: arguments["state"]?.string ?? "liquid") else { throw Failure("state is liquid or gas") }
        let fuel = ChemFuel(name: "a fuel of one's own", mixture: ChemMixture(parts, basis: basis), state: state, source: "its make-up as given; no rating is typed")
        return try Self.fuelAnswer(fuel, lambda: lambda)
    }

    /// What a fuel is and how it reaches the engine, in the units the chat speaks.
    static func fuelAnswer(_ fuel: ChemFuel, lambda: Double) throws -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        do {
            var answer: [String: JSONValue] = [
                "name": .string(fuel.name), "state": .string(fuel.state.rawValue),
                "makeUpByMass": .object(Dictionary(zip(fuel.mixture.parts.map(\.substance.name), try fuel.mixture.massFractions().map(rounded)), uniquingKeysWith: { a, _ in a })),
                "airFuelRatio": rounded(try fuel.stoichiometricAirFuel()), "heatMJkg": rounded(try fuel.lowerHeatingValue() / 1e6),
                "co2KgPerKg": rounded(try fuel.carbonDioxidePerKilogram()), "energyPerKgMixtureMJ": rounded(try fuel.energyPerStoichiometricMixture() / 1e6),
                "displacedAirPercent": rounded(try EngineFuelPaths.displacedAir(fuel: fuel, lambda: lambda) * 100),
                "chargeCoolingK": rounded(try EngineFuelPaths.chargeCooling(fuel: fuel, lambda: lambda)), "source": .string(fuel.source),
            ]
            if fuel.state == .liquid { answer["densityKgM3"] = rounded(try fuel.density()) }
            let ratings = fuel.ratings
            let typed: [(String, Double?)] = [("ron", ratings.ron), ("mon", ratings.mon), ("cetane", ratings.cetane), ("methaneNumber", ratings.methane)]
            answer["ratings"] = .object(Dictionary(uniqueKeysWithValues: typed.compactMap { key, value in value.map { (key, rounded($0)) } }))
            return .object(answer)
        } catch {
            throw Failure("\(fuel.name): \(error)")
        }
    }
}

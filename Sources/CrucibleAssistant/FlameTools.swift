import CrucibleChem
import Foundation

/// The tool that asks the chemistry module how fast a premixed flame of a fuel and air burns.
extension ToolBox {
    static let flameSpeedTool = Tool(
        spec: ToolSpec(
            name: "flame_speed",
            description: """
                How fast a premixed flame burns into its fuel and air: the laminar flame speed, found by solving a free flame in one \
                dimension on GRI-Mech 3.0 (53 species, 325 reactions) with mixture-averaged transport, in air (O2 and N2 as 1 to \
                3.76). fuel: hydrogen, methane, ethane, ethylene or propane (or H2, CH4, C2H6, C2H4, C3H8). equivalenceRatio: 0.5 \
                to 1.5 (1 when left out). temperatureK: the unburned gas's, 300 to 600 (300; the mechanism's thermo starts at 300 \
                K, so 298 or 293 cannot be asked). pressureBar: 0.5 to 10 (1.01325). accuracy: quick (a coarse grid, a few \
                seconds, a speed up to 2 % high), normal (the default, some 15 seconds) or fine (up to half a minute). The answer: \
                the speed in m/s, the burned gas's temperature, the flame's thickness (its temperature rise over its steepest \
                slope), the mass flux through it and the points of the grid. The model is not changed.
                """,
            parameters: schema(
                ["fuel": "hydrogen, methane, ethane, ethylene or propane", "accuracy": "quick, normal or fine; normal when left out"], required: ["fuel"],
                extra: [
                    "equivalenceRatio": ["type": "number", "description": "0.5 to 1.5; 1 when left out"],
                    "temperatureK": ["type": "number", "description": "of the unburned gas, 300 to 600; 300 when left out"],
                    "pressureBar": ["type": "number", "description": "0.5 to 10; 1.01325 when left out"],
                ]))
    ) { box, arguments, _ in
        try await box.flameSpeed(arguments)
    }

    private static let flameFuels = ["hydrogen": "H2", "methane": "CH4", "ethane": "C2H6", "ethylene": "C2H4", "propane": "C3H8"]

    func flameSpeed(_ arguments: JSONValue) async throws -> JSONValue {
        let fuels = Self.flameFuels
        guard let asked = arguments["fuel"]?.string else { throw Failure("fuel is needed: hydrogen, methane, ethane, ethylene or propane") }
        guard let fuel = fuels[asked.lowercased()] ?? fuels.values.first(where: { $0.lowercased() == asked.lowercased() }) else {
            throw Failure("\(asked) is not a fuel of this flame: hydrogen, methane, ethane, ethylene or propane")
        }
        func number(_ key: String, _ range: ClosedRange<Double>, _ fallback: Double) throws -> Double {
            guard let value = arguments[key]?.number else { return fallback }
            guard range.contains(value) else { throw Failure("\(key) is \(range.lowerBound) to \(range.upperBound) here: outside it the flame is not checked") }
            return value
        }
        let (equivalence, temperature, bar) = (try number("equivalenceRatio", 0.5...1.5, 1), try number("temperatureK", 300...600, 300), try number("pressureBar", 0.5...10, 1.01325))
        let mechanism = ChemMechanism.gri30, species = mechanism.species
        guard let fuelIndex = species.firstIndex(where: { $0.name == fuel }), let oxygen = species.firstIndex(where: { $0.name == "O2" }), let nitrogen = species.firstIndex(where: { $0.name == "N2" }) else {
            throw Failure("the mechanism has no \(fuel)")
        }
        // O2 a mole of the fuel needs: a carbon takes one, four hydrogens one.
        let needed = (species[fuelIndex].formula[.C] ?? 0) + (species[fuelIndex].formula[.H] ?? 0) / 4
        var moles = [Double](repeating: 0, count: species.count)
        (moles[fuelIndex], moles[oxygen], moles[nitrogen]) = (1, needed / equivalence, 3.76 * needed / equivalence)
        var flame = ChemFlame(ChemKinetics(mechanism), ChemTransport(mechanism), pressure: bar * 1e5, temperature: temperature, moleFractions: moles)
        switch arguments["accuracy"]?.string ?? "normal" {
        case "quick": (flame.refinement.slope, flame.refinement.curve, flame.refinement.significance) = (0.1, 0.2, 1e-6)
        case "normal": break
        case "fine": (flame.refinement.slope, flame.refinement.curve) = (0.02, 0.04)
        default: throw Failure("accuracy is quick, normal or fine")
        }
        report("Считаю пламя: \(fuel) с воздухом, φ \(equivalence), \(Int(temperature)) K, \(bar) бар")
        let found = flame
        let solution: ChemFlame.Solution
        do { solution = try await Task.detached { try found.solve() }.value } catch { throw Failure("the flame did not settle: \(error)") }
        var steepest = 0.0
        for i in 1..<solution.grid.count {
            steepest = max(steepest, (solution.temperatures[i] - solution.temperatures[i - 1]) / (solution.grid[i] - solution.grid[i - 1]))
        }
        let burned = solution.temperatures[solution.temperatures.count - 1]
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        return .object([
            "fuel": .string(fuel), "equivalenceRatio": rounded(equivalence), "unburnedTemperatureK": rounded(temperature), "pressureBar": rounded(bar),
            "speedMs": rounded(solution.speed), "burnedTemperatureK": rounded(burned), "flameThicknessMm": rounded((burned - temperature) / steepest * 1000),
            "massFluxKgM2s": rounded(solution.massFlux), "gridPoints": .number(Double(solution.grid.count)),
            "trust": .string(
                "A free flame in one dimension on GRI-Mech 3.0 with mixture-averaged transport, no Soret effect and no radiation. Against Cantera's own on a fine "
                    + "grid, on the same mechanism, normal accuracy is within 0.5 % in methane at 1 and 5 bar, 300 and 400 K and equivalence ratios 0.5 to 1.4, and in "
                    + "hydrogen, ethane, ethylene and propane at 1; quick can be 2 % high. What the mechanism itself misses is not in that: for methane at 1 "
                    + "atm and 300 K, equivalence ratio 1, it says 0.378 m/s where 0.34 to 0.38 has been measured."),
        ])
    }
}

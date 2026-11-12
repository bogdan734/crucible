import Foundation
import Testing

@testable import CrucibleEngine
import CrucibleChem

/// Heat exchangers, fins and radiation: the pieces a cooling circuit is built of.
@Suite struct EngineHeatExchangerTests {
    private let arrangements = EngineHeatExchanger.Arrangement.allCases

    @Test func withOneSideBoilingEveryArrangementIsTheSame() {
        // A capacity ratio of nought, as a side that boils or is far larger: 1 − e^−NTU whatever the flow.
        for arrangement in arrangements {
            for ntu in [0.1, 1, 3] {
                let found = EngineHeatExchanger.effectiveness(ntu: ntu, capacityRatio: 0, arrangement: arrangement)
                #expect(abs(found - (1 - exp(-ntu))) < 1e-12, "\(arrangement) at \(ntu): \(found)")
            }
        }
    }

    @Test func theLimitsAreIncroperas() {
        // Counterflow of equal capacities: NTU/(1 + NTU); parallel flow at large NTU: 1/(1 + Cr).
        #expect(abs(EngineHeatExchanger.effectiveness(ntu: 2, capacityRatio: 1, arrangement: .counterflow) - 2.0 / 3) < 1e-12)
        #expect(abs(EngineHeatExchanger.effectiveness(ntu: 50, capacityRatio: 0.5, arrangement: .parallel) - 1 / 1.5) < 1e-12)
        // Crossflow, both unmixed, at NTU 1 and Cr 1: 1 − exp(NTU^0.22 (e^−NTU^0.78 − 1)/Cr) = 0.4685.
        #expect(abs(EngineHeatExchanger.effectiveness(ntu: 1, capacityRatio: 1, arrangement: .crossflowUnmixed) - (1 - exp(exp(-1.0) - 1))) < 1e-12)
    }

    @Test func counterflowBeatsCrossflowBeatsParallel() {
        // Both crossflows lie between; which of the two leads depends on NTU (the unmixed one is an empirical fit, low at small NTU).
        for (ntu, ratio) in [(0.5, 0.5), (2.0, 0.8), (4.0, 0.3)] {
            let counter = EngineHeatExchanger.effectiveness(ntu: ntu, capacityRatio: ratio, arrangement: .counterflow)
            let cross = EngineHeatExchanger.effectiveness(ntu: ntu, capacityRatio: ratio, arrangement: .crossflowUnmixed)
            let mixed = EngineHeatExchanger.effectiveness(ntu: ntu, capacityRatio: ratio, arrangement: .crossflowMaxMixed)
            let parallel = EngineHeatExchanger.effectiveness(ntu: ntu, capacityRatio: ratio, arrangement: .parallel)
            #expect(counter > max(cross, mixed) && min(cross, mixed) > parallel, "\(ntu), \(ratio): \(counter) \(cross) \(mixed) \(parallel)")
        }
    }

    @Test func aFinWorksAsItsTanh() {
        // A thin plate fin: m = √(2h/(k t)), its length corrected by half its thickness for the tip; mL = 1 gives tanh 1.
        let thickness = 0.001, conductivity = 200.0, film = 50.0
        let m = (2 * film / (conductivity * thickness)).squareRoot(), length = 1 / m - thickness / 2
        let found = EngineFin.efficiency(length: length, thickness: thickness, conductivity: conductivity, film: film)
        #expect(abs(found - tanh(1.0)) < 1e-12 && EngineFin.efficiency(length: 1e-9, thickness: 1e-9, conductivity: 200, film: 50) > 0.999999, "\(found)")
    }

    @Test func aBlackPlateRadiatesSigmaTFour() {
        // σ = 5.670374419e-8 W/(m² K⁴) (CODATA 2018): 459.3 W from a square metre at 300 K to empty space; a grey one its emissivity of it.
        #expect(abs(EngineRadiation.emitted(area: 1, emissivity: 1, temperature: 300, sink: 0) - 459.30) < 0.01)
        #expect(abs(EngineRadiation.emitted(area: 2, emissivity: 0.85, temperature: 350, sink: 3) - 2 * 0.85 * 5.670374419e-8 * (pow(350, 4) - 81)) < 1e-9)
    }
}

/// What the cycle hands its walls.
@Suite struct EngineWallHeatTests {
    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// The two-litre four of the bench tests at full throttle on 95, its walls at `wall` K.
    private func engine(wall: Double) -> EngineSpec {
        EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.05e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: wall, frictionScale: 1, pressureLimit: 140e5)
    }

    @Test func theWallsTakeAFifthOfTheFuelsHeat() throws {
        // A spark engine at full load gives its coolant 17 to 26 % of the fuel's heat (Heywood, §12.1, as remembered: не проверено); the
        // walls the gas heats take that, less what the exhaust ports add, so between a tenth and a third here.
        let fuel = ChemFuels.named("95")!
        let point = try #require(try EngineBench.sweep(engine(wall: 450), fuel: fuel, speeds: [3000]).first)
        let fuelHeat = point.specificConsumption * point.power * (try fuel.lowerHeatingValue())
        #expect((0.1...0.33).contains(point.heatToWalls / fuelHeat), "\(point.heatToWalls) W of \(fuelHeat) W")
        // Hotter walls take less.
        let hot = try #require(try EngineBench.sweep(engine(wall: 550), fuel: fuel, speeds: [3000]).first)
        #expect(hot.heatToWalls < point.heatToWalls, "\(hot.heatToWalls) against \(point.heatToWalls)")
    }
}

/// Cooling by air over fins, and by radiation where there is no air.
@Suite struct EngineAirAndSpaceCoolingTests {
    @Test func airFlowsOverAPlateAsPohlhausenHasIt() {
        // 10 m/s over 50 mm of plate at 300 K, air at 300 K and 1 atm: Re ≈ 31 900, Pr ≈ 0.71, h = 0.664 Re^½ Pr^⅓ k/L ≈ 55 W/(m² K).
        let film = EngineAirFilm.coefficient(speed: 10, length: 0.05, surface: 300, air: (300, 101_325))
        let viscosity = 1.458e-6 * pow(300.0, 1.5) / 410.4, conductivity = 2.64638e-3 * pow(300.0, 1.5) / (300 + 245.4 * pow(10, -12.0 / 300))
        let reynolds = 101_325 / (287.05 * 300) * 10 * 0.05 / viscosity, prandtl = viscosity * 1006 / conductivity
        #expect(abs(film - 0.664 * reynolds.squareRoot() * pow(prandtl, 1.0 / 3) * conductivity / 0.05) < 1e-9 && (50...60).contains(film), "\(film)")
        // Its conductivity at 300 K is the standard's 0.02624 W/(m K).
        #expect(abs(conductivity - 0.02624) < 1e-4, "\(conductivity)")
        // A plate at 400 K in that air is worked at the film between them, 350 K.
        let hot = EngineAirFilm.coefficient(speed: 10, length: 0.05, surface: 400, air: (300, 101_325))
        let between = (viscosity: 1.458e-6 * pow(350.0, 1.5) / 460.4, conductivity: 2.64638e-3 * pow(350.0, 1.5) / (350 + 245.4 * pow(10, -12.0 / 350)))
        let run = 101_325 / (287.05 * 350) * 10 * 0.05 / between.viscosity, ratio = between.viscosity * 1006 / between.conductivity
        #expect(abs(hot - 0.664 * run.squareRoot() * pow(ratio, 1.0 / 3) * between.conductivity / 0.05) < 1e-9, "\(hot)")
    }

    @Test func aFinnedCylinderRunsHotterInSlowerAir() {
        // 3 kW off 0.02 m² of bare wall and 0.4 m² of aluminium fins 30 mm high and 2 mm thick, 60 mm along the air: the wall's
        // temperature sheds it exactly, and slower air leaves it hotter.
        let wall = EngineFinnedWall(bareArea: 0.02, finArea: 0.4, finHeight: 0.03, finThickness: 0.002, conductivity: 180, finChord: 0.06)
        let fast = wall.temperature(heat: 3000, speed: 30, air: (293.15, 101_325)), slow = wall.temperature(heat: 3000, speed: 10, air: (293.15, 101_325))
        let film = EngineAirFilm.coefficient(speed: 30, length: 0.06, surface: fast, air: (293.15, 101_325))
        let shed = film * (0.02 + EngineFin.efficiency(length: 0.03, thickness: 0.002, conductivity: 180, film: film) * 0.4) * (fast - 293.15)
        #expect(abs(shed - 3000) < 1e-6 && slow > fast + 20, "\(fast), \(slow)")
    }

    @Test func inSpaceOnlyRadiationLeaves() {
        // 5 kW off 7 m² at an emissivity of 0.85 to a 3 K sky: (Q/(εσA) + 3⁴)^¼ = 348.9 K; and an engine that breathes air will not run.
        let temperature = EngineRadiation.temperature(heat: 5000, area: 7, emissivity: 0.85, sink: 3)
        #expect(abs(EngineRadiation.emitted(area: 7, emissivity: 0.85, temperature: temperature, sink: 3) - 5000) < 1e-9 && abs(temperature - 348.91) < 0.01, "\(temperature)")
    }
}

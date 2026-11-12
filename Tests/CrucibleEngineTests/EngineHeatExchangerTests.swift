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

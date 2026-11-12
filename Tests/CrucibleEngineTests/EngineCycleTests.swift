import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// One cylinder from inlet closing to exhaust opening, one zone: against Otto, against the adiabat, and with a real charge of petrol
/// and air burnt to equilibrium.
@Suite struct EngineCycleTests {
    /// 86 x 86 mm, rod 143 mm, 10 : 1.
    private let geometry = EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10)

    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// Air as an ideal gas of constant heat capacity, γ = 1.4, that releases `release` J/kg when it burns.
    private func ideal(_ release: Double = 0) -> EngineIdealGas { EngineIdealGas(heatCapacity: 717.5, gasConstant: 287, heatRelease: release) }

    /// What a bar at `temperature` fills the cylinder with at bottom dead centre.
    private func charge(_ gasConstant: Double, temperature: Double = 300, at angle: Double = -.pi) -> EngineCharge {
        EngineCharge(mass: 1e5 * geometry.volume(at: angle) / (gasConstant * temperature), temperature: temperature, angle: angle)
    }

    @Test func wiebesCurveBurnsTheChargeFromStartToEnd() {
        let burn = EngineCombustion(start: -0.2, duration: 0.8, efficiency: 0.98)
        #expect(burn.burnt(at: -0.3) == 0 && burn.burnt(at: -0.2) == 0 && burn.burnt(at: 0.6) == 0.98 && burn.burnt(at: 2) == 0.98)
        // Half way: (1 − e^(−5/8)) / (1 − e^(−5)) of it.
        #expect(abs(burn.burnt(at: 0.2) - 0.98 * (1 - exp(-0.625)) / (1 - exp(-5))) < 1e-12)
    }

    @Test func woschnisCorrelationGivesTheHandNumbers() {
        // Heywood eq. 12.19 and 12.20: B 86 mm, 10 bar, 800 K, 2000 rpm (5.73 m/s): w = 2.28 x 5.733 = 13.07 m/s, h = 264.7 W/(m² K).
        let speed = EngineCycle.gasSpeed(meanPistonSpeed: 5.7333, combustionRise: 0)
        #expect(abs(speed - 13.072) < 1e-3 && abs(EngineCycle.gasSpeed(meanPistonSpeed: 5.7333, combustionRise: 1000) - speed - 3.24) < 1e-9)
        #expect(abs(EngineCycle.filmCoefficient(bore: 0.086, pressure: 10e5, temperature: 800, gasSpeed: speed) - 264.7) / 264.7 < 1e-3)
        // The wall at top dead centre: head and crown, 2 x 5809 mm², and the liner over the clearance height.
        let crown = Double.pi / 4 * 0.086 * 0.086
        #expect(abs(geometry.wallArea(at: 0) - (2 * crown + .pi * 0.086 * geometry.clearance / crown)) < 1e-15)
        #expect(abs(geometry.wallArea(at: .pi) - geometry.wallArea(at: 0) - .pi * 0.086 * 0.086) < 1e-15)
    }

    @Test func anIdealGasBurntAtTopDeadCentreGivesOttosEfficiency() throws {
        let start = charge(287)
        let burn = EngineCombustion(start: degrees(-0.25), duration: degrees(0.5), efficiency: 1)
        let cycle = try EngineCycle.closed(
            geometry: geometry, fluid: ideal(2.5e6), charge: start, opening: .pi, combustion: burn, wallTemperature: nil, rpm: 2000)
        let otto = 1 - pow(10, 1 - (717.5 + 287) / 717.5)
        #expect(abs(cycle.work / (start.mass * 2.5e6) - otto) / otto < 0.005, "\(cycle.work / (start.mass * 2.5e6)) against \(otto)")
        #expect(abs(cycle.peakAngle) < degrees(1), "the peak is where the heat goes in: \(cycle.peakAngle)")
    }

    @Test func aCrankedCylinderWithoutLossesFollowsTheAdiabat() throws {
        let cycle = try EngineCycle.closed(
            geometry: geometry, fluid: ideal(), charge: charge(287), opening: .pi, combustion: nil, wallTemperature: nil, rpm: 2000)
        let gamma = (717.5 + 287) / 717.5
        let first = cycle.pressures[0] * pow(geometry.volume(at: cycle.angles[0]), gamma)
        for (angle, pressure) in zip(cycle.angles, cycle.pressures) {
            #expect(abs(pressure * pow(geometry.volume(at: angle), gamma) / first - 1) < 1e-3, "at \(angle * 180 / .pi)°")
        }
        #expect(abs(cycle.work) < 1e-6 * cycle.peakPressure * geometry.displacement, "what compression takes, expansion gives back")
    }

    @Test func wallsColderThanTheGasBendTheCompressionBelowTheAdiabat() throws {
        // Warm air in cold walls: heat leaves all the way, so p V^n holds with n below γ, and work is lost.
        func cranked(_ walls: Double?) throws -> EngineCycleResult {
            try EngineCycle.closed(
                geometry: geometry, fluid: ideal(), charge: charge(287, temperature: 450), opening: .pi, combustion: nil, wallTemperature: walls, rpm: 2000)
        }
        let adiabatic = try cranked(nil), cooled = try cranked(350)
        func exponent(_ cycle: EngineCycleResult) -> Double {
            let (early, late) = (cycle.angles.firstIndex { $0 >= degrees(-120) } ?? 0, cycle.angles.firstIndex { $0 >= degrees(-30) } ?? 0)
            return log(cycle.pressures[late] / cycle.pressures[early])
                / log(geometry.volume(at: cycle.angles[early]) / geometry.volume(at: cycle.angles[late]))
        }
        #expect(abs(exponent(adiabatic) - 1.4) < 1e-3 && exponent(cooled) < 1.39, "\(exponent(adiabatic)), \(exponent(cooled))")
        #expect(cooled.heatLoss > 0 && cooled.work < 0 && cooled.peakPressure < adiabatic.peakPressure, "\(cooled)")
    }

    @Test func theChargeHoldsTheHeatOfItsFuel() throws {
        // Fresh charge less burnt gas at room temperature is the fuel's heat as a vapour, less what the residual gas cannot give.
        let petrol = try #require(ChemFuels.named("95"))
        let mixture = try EngineMixture(fuel: petrol, lambda: 1, residual: 0.05)
        var vapour = petrol
        vapour.state = .gas
        let wanted = 0.95 * mixture.fuelShare * (try vapour.lowerHeatingValue())
        let fresh = try mixture.unburnt(298.15), burnt = try mixture.burnt(298.15, pressure: 1e5)
        let found = (fresh.energy + fresh.gasConstant * 298.15) - (burnt.energy + burnt.gasConstant * 298.15)
        #expect(abs(found - wanted) / wanted < 1e-3, "\(found) against \(wanted) J/kg")
        #expect(abs(mixture.fuelShare - 1 / (1 + (try petrol.stoichiometricAirFuel()))) < 1e-12)
    }

    @Test func petrolBurntNearTopDeadCentrePeaksWhereEnginesDo() throws {
        // A charge at 1 bar and 330 K when the inlet shuts 40° after bottom dead centre, spark 20° before the top, 50° of burning.
        let petrol = try #require(ChemFuels.named("95"))
        let mixture = try EngineMixture(fuel: petrol, lambda: 1, residual: 0.05)
        let closing = degrees(-140), fresh = try mixture.unburnt(330)
        let start = EngineCharge(mass: 1e5 * geometry.volume(at: closing) / (fresh.gasConstant * 330), temperature: 330, angle: closing)
        let cycle = try EngineCycle.closed(
            geometry: geometry, fluid: mixture, charge: start, opening: degrees(130),
            combustion: EngineCombustion(start: degrees(-20), duration: degrees(50), efficiency: 0.98), wallTemperature: 450, rpm: 2000)
        let fuelHeat = start.mass * (1 - 0.05) * mixture.fuelShare * (try petrol.lowerHeatingValue())
        let efficiency = cycle.work / fuelHeat
        #expect((30e5...80e5).contains(cycle.peakPressure) && (degrees(5)...degrees(25)).contains(cycle.peakAngle), "\(cycle.peakPressure), \(cycle.peakAngle)")
        #expect((0.30...0.45).contains(efficiency) && cycle.peakTemperature < 3000, "η \(efficiency), \(cycle.peakTemperature) K")
        // Heywood §12.1: a tenth to a quarter of the fuel's heat goes to the walls.
        #expect((0.10...0.25).contains(cycle.heatLoss / fuelHeat), "\(cycle.heatLoss / fuelHeat)")
        // When the exhaust opens the gas is 98 % burnt, more moles than the charge was: p V = m R T with the mixture's R.
        let (last, opening) = (cycle.temperatures.count - 1, degrees(130))
        let (temperature, pressure) = (cycle.temperatures[last], cycle.pressures[last])
        let gas = 0.02 * (try mixture.unburnt(temperature)).gasConstant + 0.98 * (try mixture.burnt(temperature, pressure: pressure)).gasConstant
        #expect(abs(pressure * geometry.volume(at: opening) / (start.mass * temperature) - gas) / gas < 1e-6)
    }

    @Test func hotBurntGasHoldsMoreEnergyTheLessItIsPressed() throws {
        // At 2800 K a gas at low pressure is more dissociated, and dissociation stores energy; between the table's pressures it is
        // read along the log of pressure.
        let mixture = try EngineMixture(fuel: try #require(ChemFuels.named("95")), lambda: 1, residual: 0)
        let (low, high) = (EngineBurntTable.pressures[3], EngineBurntTable.pressures[4])
        let (a, middle, b) = (try mixture.burnt(2800, pressure: low), try mixture.burnt(2800, pressure: (low * high).squareRoot()), try mixture.burnt(2800, pressure: high))
        #expect(a.energy > middle.energy && middle.energy > b.energy && abs(middle.energy - (a.energy + b.energy) / 2) < 1e-6 * abs(a.energy), "\(a), \(middle), \(b)")
        #expect(a.gasConstant > b.gasConstant, "more moles when dissociated")
    }

    @Test func aStateOutsideTheBurntGasTableIsRefused() throws {
        let mixture = try EngineMixture(fuel: try #require(ChemFuels.named("95")), lambda: 1, residual: 0)
        #expect(throws: EngineError.outOfTable(temperature: 4000, pressure: 1e5)) { try mixture.burnt(4000, pressure: 1e5) }
        #expect(throws: EngineError.outOfTable(temperature: 1000, pressure: 1e9)) { try mixture.burnt(1000, pressure: 1e9) }
    }
}

/// Every mixture an engine may run on has its burnt gas tabled: lean and rich, petrol, natural gas and hydrogen.
@Suite struct EngineBurntTableTests {
    @Test func leanAndRichMixturesHaveTheirTables() throws {
        var failed: [String] = []
        for name in ["95", "CNG", "hydrogen", "E85"] {
            for lambda in [0.7, 0.85, 1.0, 1.2, 1.5, 2.0, 2.5] {
                do {
                    _ = try EngineMixture(fuel: ChemFuels.named(name)!, lambda: lambda, residual: 0)
                } catch {
                    failed.append("\(name) at λ \(lambda): \(error)")
                }
            }
        }
        #expect(failed.isEmpty, "\(failed)")
    }
}

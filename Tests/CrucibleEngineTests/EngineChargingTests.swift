import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// A turbocharger and a supercharger at their means: the compressor's work and heat, the turbine that pays for it, the wastegate.
@Suite struct EngineChargingTests {
    private let air = (gamma: 1.4, constant: 287.0)
    private let exhaust = (gamma: 1.33, constant: 290.0)

    @Test func aCompressorHeatsWhatItCompresses() {
        // 1 bar and 300 K pressed to 2 bar at 75 %: 300 (1 + (2^0.2857 − 1)/0.75) = 387.6 K, and 1004.5 · 87.6 W for each kg/s.
        let pressed = EngineCharging.compress(flow: 1, temperature: 300, ratio: 2, efficiency: 0.75, gas: air)
        #expect(abs(pressed.temperature - 387.60) < 0.01 && abs(pressed.power - 1004.5 * 87.60) < 10, "\(pressed)")
    }

    @Test func theTurbineDrivesTheCompressorFromItsBackPressure() {
        // 0.1 kg/s of air pressed to 2 bar takes 8.8 kW; 0.1 kg/s of exhaust at 1000 K through 3.5 cm² of turbine at 70 %, 95 % of it
        // reaching the shaft: the back pressure that pays for it exactly, near 1.87 bar, and the fifth of the gas it leaves passing round it
        // through the wastegate.
        let turbo = EngineTurbo(boost: 2e5, compressorEfficiency: 0.75, turbineEfficiency: 0.7, turbineArea: 3.5e-4, mechanicalEfficiency: 0.95)
        let found = EngineCharging.balance(
            turbo, air: 0.1, exhaust: 0.1, exhaustTemperature: 1000, ambient: (1e5, 300), outlet: 1.02e5, airGas: air, exhaustGas: exhaust)
        let needed = EngineCharging.compress(flow: 0.1, temperature: 300, ratio: 2, efficiency: 0.75, gas: air).power
        let through = EngineValves.massFlow(
            area: 3.5e-4, upstreamPressure: found.backPressure, upstreamTemperature: 1000, downstreamPressure: 1.02e5, gasConstant: 290, gamma: 1.33)
        let delivered = 0.95 * 0.7 * through * 1.33 * 290 / 0.33 * 1000 * (1 - pow(1.02e5 / found.backPressure, 0.33 / 1.33))
        #expect(abs(found.manifold - 2e5) < 1e-6 && abs(delivered / needed - 1) < 1e-6, "\(found)")
        #expect((0.1...0.3).contains(found.wastegate) && abs(found.wastegate - (1 - through / 0.1)) < 1e-9 && (1.8e5...1.95e5).contains(found.backPressure), "\(found)")
    }

    @Test func tooLittleExhaustCannotReachTheBoost() {
        // A tenth of the flow: all of it through the turbine still cannot pay for 2 bar; the shaft balances at a lower boost.
        let turbo = EngineTurbo(boost: 2e5, compressorEfficiency: 0.75, turbineEfficiency: 0.7, turbineArea: 8e-4, mechanicalEfficiency: 0.95)
        let found = EngineCharging.balance(
            turbo, air: 0.01, exhaust: 0.01, exhaustTemperature: 900, ambient: (1e5, 300), outlet: 1.02e5, airGas: air, exhaustGas: exhaust)
        let needed = EngineCharging.compress(flow: 0.01, temperature: 300, ratio: found.manifold / 1e5, efficiency: 0.75, gas: air).power
        let delivered = 0.95 * 0.7 * 0.01 * 1.33 * 290 / 0.33 * 900 * (1 - pow(1.02e5 / found.backPressure, 0.33 / 1.33))
        #expect(found.manifold < 2e5 && found.manifold > 1e5 && found.wastegate == 0 && abs(delivered / needed - 1) < 1e-6, "\(found)")
    }

    @Test func anIntercoolerTakesBackHeatAndSomePressure() {
        // Pressed to 2 bar at 387.6 K, cooled at 70 % toward 300 K: 326.3 K; 0.1 kg/s loses 5 kPa at 5e5 Pa per (kg/s)².
        var turbo = EngineTurbo(boost: 2e5, compressorEfficiency: 0.75, turbineEfficiency: 0.7, turbineArea: 3.5e-4, mechanicalEfficiency: 0.95)
        turbo.intercooler = EngineIntercooler(effectiveness: 0.7, loss: 5e5)
        let found = EngineCharging.balance(
            turbo, air: 0.1, exhaust: 0.1, exhaustTemperature: 1000, ambient: (1e5, 300), outlet: 1.02e5, airGas: air, exhaustGas: exhaust)
        // The wastegate holds the manifold at 2 bar, so the compressor presses to 2.05 bar.
        let pressed = EngineCharging.compress(flow: 0.1, temperature: 300, ratio: 2.05, efficiency: 0.75, gas: air)
        #expect(abs(found.manifold - 2e5) < 1e-6 && abs(found.temperature - (pressed.temperature - 0.7 * (pressed.temperature - 300))) < 1e-9, "\(found)")
    }

    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// A two-litre four of 86 × 86 mm at 9.5 : 1 on 98, four valves a cylinder, charged by `boost` from a room at 1 bar and 300 K.
    private func engine(_ boost: EngineBoost?) -> EngineSpec {
        EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 9.5), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.05e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 140e5, boost: boost)
    }

    private let premium = ChemFuels.named("98")!

    @Test func aTurboHoldsItsBoostAtSpeedAndLagsBelowIt() throws {
        // 1.8 bar in the manifold behind an intercooler: at 1000 rpm the exhaust cannot pay for it, the wastegate shut (1.31 bar when this
        // was written); at 3500 it holds, the wastegate open, and the engine makes far more than without it.
        let turbo = EngineTurbo(
            boost: 1.8e5, compressorEfficiency: 0.72, turbineEfficiency: 0.7, turbineArea: 3e-4, mechanicalEfficiency: 0.95,
            intercooler: EngineIntercooler(effectiveness: 0.75, loss: 2e5))
        let charged = try EngineBench.sweep(engine(.turbo(turbo)), fuel: premium, speeds: [1000, 3500])
        let plain = try EngineBench.sweep(engine(nil), fuel: premium, speeds: [3500])
        #expect(charged[0].boostPressure < 1.75e5 && charged[0].wastegate == 0, "\(charged[0].boostPressure), \(charged[0].wastegate)")
        #expect(abs(charged[1].boostPressure / 1.8e5 - 1) < 0.001 && charged[1].wastegate > 0, "\(charged[1].boostPressure), \(charged[1].wastegate)")
        #expect(charged[1].torque > 1.4 * plain[0].torque && charged[1].backPressure > 1.05e5, "\(charged[1].torque) against \(plain[0].torque)")
        #expect(charged.allSatisfy { $0.chargerPower == 0 }, "a turbine drives its compressor, not the crank")
    }

    @Test func aChokedCompressorPassesNoMoreAir() throws {
        // At 3500 rpm the engine would take about 0.1 kg/s at 1.8 bar; a compressor that chokes at 0.08 kg/s (at 1 bar and 298.15 K)
        // passes 0.08 × √(298.15/330) kg/s of a room at 330 K, and the manifold falls to what that fills.
        var turbo = EngineTurbo(
            boost: 1.8e5, compressorEfficiency: 0.72, turbineEfficiency: 0.7, turbineArea: 3e-4, mechanicalEfficiency: 0.95,
            intercooler: EngineIntercooler(effectiveness: 0.75, loss: 2e5))
        func warm(_ boost: EngineBoost) -> EngineSpec {
            var spec = engine(boost)
            spec.intakeTemperature = 330
            return spec
        }
        let free = try #require(try EngineBench.sweep(warm(.turbo(turbo)), fuel: premium, speeds: [3500]).first)
        turbo.choke = 0.08
        let choked = try #require(try EngineBench.sweep(warm(.turbo(turbo)), fuel: premium, speeds: [3500]).first)
        let share = try EngineRun(engine(nil), fuel: premium).fresh.fuelShare
        func air(_ point: EnginePoint) -> Double { point.specificConsumption * point.power * (1 - share) / share }
        #expect(air(free) > 0.09 && abs(free.boostPressure / 1.8e5 - 1) < 0.001, "\(air(free)) kg/s at \(free.boostPressure)")
        #expect(abs(air(choked) / (0.08 * (298.15 / 330.0).squareRoot()) - 1) < 0.005 && choked.boostPressure < 1.7e5, "\(air(choked)) kg/s at \(choked.boostPressure)")
    }

    @Test func aSuperchargerTakesItsDriveFromTheCrank() throws {
        // A litre a turn at twice the crank's speed fills more than the engine takes at 2000 rpm: the bypass holds 1.6 bar, and the drive
        // costs torque that the charge more than pays back, though the denser charge knocks and puts the spark well back.
        let charger = EngineSupercharger(displacement: 1e-3, ratio: 2, volumetricEfficiency: 0.8, efficiency: 0.6, boost: 1.6e5)
        let charged = try #require(try EngineBench.sweep(engine(.supercharger(charger)), fuel: premium, speeds: [2000]).first)
        let plain = try #require(try EngineBench.sweep(engine(nil), fuel: premium, speeds: [2000]).first)
        #expect(abs(charged.boostPressure / 1.6e5 - 1) < 0.001 && charged.chargerPower > 1000, "\(charged.boostPressure), \(charged.chargerPower)")
        #expect(charged.torque > 1.1 * plain.torque && charged.sparkRetard > plain.sparkRetard + degrees(10), "\(charged.torque) against \(plain.torque)")
        // The drive is out of the torque, the power and the brake mean pressure alike.
        let omega = 2000 * Double.pi / 30, swept = 0.086 * 0.086 * .pi / 4 * 0.086 * 4
        #expect(abs(charged.power - charged.torque * omega) < 1e-6 * charged.power && abs(charged.bmep * swept / (4 * .pi) - charged.torque) < 1e-6 * charged.torque)
    }

    @Test func aChargerWithPipesIsRefused() throws {
        var piped = engine(.supercharger(EngineSupercharger(displacement: 1e-3, ratio: 2, volumetricEfficiency: 0.8, efficiency: 0.6, boost: 1.6e5)))
        piped.intakeDucts = EngineDucts(runnerLength: 0.3, runnerDiameter: 0.04, volume: 3e-3, pipeLength: 0.3, pipeDiameter: 0.06, wallTemperature: 320)
        piped.exhaustDucts = EngineDucts(runnerLength: 0.5, runnerDiameter: 0.035, volume: 1e-3, pipeLength: 1, pipeDiameter: 0.045, wallTemperature: 600)
        #expect(throws: EngineError.boostedPipes) { try EngineBench.sweep(piped, fuel: premium, speeds: [2000]) }
    }
}

import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// Cylinders breathing through pipes: the waves in the runners fill the cylinder better at some speeds than at others.
@Suite(.serialized) struct EngineWaveTests {
    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// A single cylinder of 86 × 86 mm at 10 : 1 with four valves, breathing through an intake runner `runner` m long and 40 mm wide from
    /// a 3 l plenum, and out through a 0.5 m runner into a litre and a metre of tail pipe.
    private func single(runner: Double) -> EngineSpec {
        EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 1,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.0e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 120e5,
            intakeDucts: EngineDucts(runnerLength: runner, runnerDiameter: 0.04, volume: 3e-3, pipeLength: 0.3, pipeDiameter: 0.06, wallTemperature: 320),
            exhaustDucts: EngineDucts(runnerLength: 0.5, runnerDiameter: 0.035, volume: 1e-3, pipeLength: 1, pipeDiameter: 0.045, wallTemperature: 600))
    }

    private let petrol = ChemFuels.named("95")!

    /// The speed at which the cylinder fills best, among `speeds`.
    private func bestFilling(_ spec: EngineSpec, speeds: [Double]) throws -> Double {
        let points = try EngineBench.sweep(spec, fuel: petrol, speeds: speeds)
        return points.max { $0.volumetricEfficiency < $1.volumetricEfficiency }?.rpm ?? 0
    }

    @Test func aLongerIntakeRunnerTunesToALowerSpeed() throws {
        // Heywood's example of intake tuning: the wave a longer runner sends back reaches the valve later, so it rams the charge in at a
        // lower speed. 0.25 m fills best at 5000 rpm here, 0.6 m at 4000, both above 1.
        let speeds = [3000.0, 4000, 5000, 6000]
        let short = try bestFilling(single(runner: 0.25), speeds: speeds), long = try bestFilling(single(runner: 0.6), speeds: speeds)
        #expect(long < short, "0.6 m at \(long) rpm, 0.25 m at \(short)")
        let rammed = try #require(try EngineBench.sweep(single(runner: 0.6), fuel: petrol, speeds: [4000]).first)
        #expect(rammed.volumetricEfficiency > 1 && rammed.warnings.isEmpty, "\(rammed.volumetricEfficiency), \(rammed.warnings)")
    }

    @Test func fourCylindersSweepFiveSpeedsInSixSeconds() throws {
        // The processor time on a performance core for a four of 2 l with its pipes: 25 speeds within half a minute, five within six seconds.
        var four = single(runner: 0.4)
        four.cylinders = 4
        let (spec, fuel) = (four, petrol)
        let (points, seconds) = try processorTime { try EngineBench.sweep(spec, fuel: fuel, speeds: [2000, 3000, 4000, 5000, 6000]) }
        #expect(seconds < 6 && points.allSatisfy { $0.torque > 0 && (0.7...1.3).contains($0.volumetricEfficiency) }, "\(seconds) s, \(points.map(\.volumetricEfficiency))")
        // Breathing costs work at full throttle, a little: the pumping mean pressure is below nothing and above −1.5 bar.
        #expect(points.allSatisfy { (-1.5e5..<0).contains($0.pumping) }, "\(points.map(\.pumping))")
    }

    @Test func aDieselBreathesThroughPipesToo() throws {
        // The same cylinder at 17 : 1 on diesel, injected 6° before the top at λ 1.6: it lights after its delay and works.
        var diesel = single(runner: 0.4)
        diesel.geometry.compressionRatio = 17
        (diesel.ignition, diesel.injectionTiming, diesel.delivery, diesel.lambda) = (.compression, degrees(6), .direct, 1.6)
        let point = try #require(try EngineBench.sweep(diesel, fuel: ChemFuels.named("diesel")!, speeds: [2000]).first)
        #expect(point.torque > 0 && point.ignitionDelay > 0 && point.warnings.isEmpty, "\(point.torque), \(point.warnings)")
    }

    @Test func inTheOpenTheWavesAgreeWithTheConstantPressureBench() throws {
        // Runners 60 mm long and 80 mm wide into 50 l on each side: nothing for a wave to tune, so the cylinders breathe as from and into
        // constant pressures, and the bench without pipes says the same within 1.5 % (0.7 % when this was written), port or direct, one
        // cylinder or four.
        for (delivery, rpm, cylinders) in [(EngineDelivery.port, 2000.0, 4), (.port, 6000, 1), (.direct, 4000, 1)] {
            var open = single(runner: 0.06)
            (open.delivery, open.cylinders) = (delivery, cylinders)
            open.intakeDucts = EngineDucts(runnerLength: 0.06, runnerDiameter: 0.08, volume: 0.05, pipeLength: 0.06, pipeDiameter: 0.3, wallTemperature: 300)
            open.exhaustDucts = EngineDucts(runnerLength: 0.06, runnerDiameter: 0.08, volume: 0.05, pipeLength: 0.06, pipeDiameter: 0.3, wallTemperature: 450)
            var plain = open
            (plain.intakeDucts, plain.exhaustDucts) = (nil, nil)
            let waves = try #require(try EngineBench.sweep(open, fuel: petrol, speeds: [rpm]).first)
            let still = try #require(try EngineBench.sweep(plain, fuel: petrol, speeds: [rpm]).first)
            #expect(abs(waves.volumetricEfficiency / still.volumetricEfficiency - 1) < 0.015 && abs(waves.torque / still.torque - 1) < 0.015, "\(delivery) \(rpm): \(waves.volumetricEfficiency) / \(still.volumetricEfficiency), \(waves.torque) / \(still.torque)")
            #expect(abs(waves.residual - still.residual) < 0.003 && abs(waves.pumping - still.pumping) < 0.01e5 && abs(waves.sparkRetard - still.sparkRetard) < degrees(0.5), "\(delivery) \(rpm)")
            // The heat the walls take is counted alike, with the valves shut and open.
            #expect(abs(waves.heatToWalls / still.heatToWalls - 1) < 0.015, "\(delivery) \(rpm): \(waves.heatToWalls) / \(still.heatToWalls)")
            // What knock costs is worked out alike, from the cycles the pipes settled on.
            #expect(abs(waves.knockCost - still.knockCost) < 0.5 * Double(cylinders) && (waves.knockCost > 0) == waves.knockLimited, "\(delivery) \(rpm): \(waves.knockCost) / \(still.knockCost)")
        }
    }

    @Test func aSecondRunAtTheSameSpeedFindsTheSameCycle() throws {
        // The cycles are run until the charges are near where they are heading: started cold or from the settled state, the same speed
        // gives the same filling within 1 %, though the 3 l plenum warms by a fraction of a kelvin a cycle for twenty cycles.
        let points = try EngineBench.sweep(single(runner: 0.4), fuel: petrol, speeds: [4000, 4000])
        #expect(abs(points[0].volumetricEfficiency / points[1].volumetricEfficiency - 1) < 0.01, "\(points.map(\.volumetricEfficiency))")
        #expect(points.allSatisfy { $0.warnings.isEmpty }, "\(points.map(\.warnings))")
    }

    @Test func pipesOnOneSideOnlyAreRefused() throws {
        var lopsided = single(runner: 0.4)
        lopsided.exhaustDucts = nil
        #expect(throws: EngineError.oneSidedDucts) { try EngineBench.sweep(lopsided, fuel: petrol, speeds: [3000]) }
    }
}

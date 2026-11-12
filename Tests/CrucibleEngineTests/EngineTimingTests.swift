import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// Cams moved along the crank, and variable timing that the bench sets for the best torque at each speed.
@Suite(.serialized) struct EngineTimingTests {
    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    private var valves: EngineValves {
        EngineValves(
            intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
            exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
            perCylinder: 2, discharge: 0.6)
    }

    /// A two-litre four of 86 × 86 mm at 10 : 1 on 95, its valves `valves`.
    private func engine(_ valves: EngineValves) -> EngineSpec {
        EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 4, valves: valves,
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.05e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 120e5)
    }

    private let petrol = ChemFuels.named("95")!

    @Test func aShiftedCamMovesItsEvents() {
        // 10° later on the intake: it opens at 360° − 10° + 10° and shuts at 540° + 50° + 10°; the exhaust 5° earlier opens at 125°.
        var moved = valves
        (moved.intakeShift, moved.exhaustShift) = (degrees(10), degrees(-5))
        #expect(abs(moved.intakeOpening - degrees(360)) < 1e-12 && abs(moved.intakeClosing - degrees(600)) < 1e-12)
        #expect(abs(moved.exhaustOpening - degrees(125)) < 1e-12 && abs(moved.exhaustClosing - degrees(365)) < 1e-12)
        #expect(abs(moved.intakeArea(at: degrees(470)) - valves.intakeArea(at: degrees(460))) < 1e-15)
    }

    @Test func variableTimingNeverLosesTorque() throws {
        // Phasers of ±30° on the intake and ±20° on the exhaust, set for the best torque at each speed: never less than the fixed cams.
        var phased = valves
        (phased.intakeRange, phased.exhaustRange) = (degrees(-30)...degrees(30), degrees(-20)...degrees(20))
        let speeds = [2000.0, 4000, 6000]
        let fixed = try EngineBench.sweep(engine(valves), fuel: petrol, speeds: speeds)
        let variable = try EngineBench.sweep(engine(phased), fuel: petrol, speeds: speeds)
        for (cam, phaser) in zip(fixed, variable) {
            #expect(phaser.torque >= cam.torque * (1 - 1e-4), "\(phaser.rpm): \(phaser.torque) against \(cam.torque)")
        }
        // A phaser on the exhaust alone turns the exhaust cam alone.
        var exhaustOnly = valves
        exhaustOnly.exhaustRange = degrees(-20)...degrees(20)
        let turned = try EngineBench.sweep(engine(exhaustOnly), fuel: petrol, speeds: [6000])
        #expect(turned.allSatisfy { $0.intakeShift == 0 && $0.exhaustShift != 0 }, "\(turned.map { ($0.intakeShift, $0.exhaustShift) })")
    }

    @Test func theBestIntakeClosingComesLaterAtHigherSpeed() throws {
        // Slow, a late closing pushes the charge back out; fast, the rush of the gas in the runner keeps it coming in after the bottom: the
        // best intake shift moves later as the speed rises. Only a runner has gas whose rush counts, so one cylinder breathes through
        // pipes here; the plain bench, fed straight from a constant pressure, fills best near the cam's own timing at every speed.
        var phased = valves
        phased.intakeRange = degrees(2)...degrees(18)
        var spec = engine(phased)
        spec.cylinders = 1
        spec.intakeDucts = EngineDucts(runnerLength: 0.4, runnerDiameter: 0.04, volume: 3e-3, pipeLength: 0.3, pipeDiameter: 0.06, wallTemperature: 320)
        spec.exhaustDucts = EngineDucts(runnerLength: 0.5, runnerDiameter: 0.035, volume: 1e-3, pipeLength: 1, pipeDiameter: 0.045, wallTemperature: 600)
        let points = try EngineBench.sweep(spec, fuel: petrol, speeds: [2000, 6500])
        // With a 0.4 m runner, tuned near 5000 rpm, the best turn moves from about 7.6° to 9.8°: past the degree the search is good to.
        #expect(points[1].intakeShift > points[0].intakeShift + degrees(1.5), "\(points.map { $0.intakeShift * 180 / .pi })")
    }
}

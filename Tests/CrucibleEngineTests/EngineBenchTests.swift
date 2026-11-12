import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// The whole four strokes over a sweep of speeds: gas let in and out through the valves, friction, and what the crank gives.
@Suite struct EngineBenchTests {
    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// A two-litre four of 86 x 86 mm at 10 : 1, four valves a cylinder, at full throttle on 95.
    private var twoLitre: EngineSpec {
        EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.05e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 120e5)
    }

    private let petrol = ChemFuels.named("95")!

    @Test func theOrificeEquationChokesAtTheCriticalRatio() {
        // Heywood eq. C.9: 1 cm² from 1 bar and 300 K, γ 1.4: 0.02334 kg/s once the pressure beyond is under 0.528 of it.
        func flow(_ ratio: Double) -> Double {
            EngineValves.massFlow(area: 1e-4, upstreamPressure: 1e5, upstreamTemperature: 300, downstreamPressure: ratio * 1e5, gasConstant: 287, gamma: 1.4)
        }
        #expect(abs(flow(0.3) - 0.023336) / 0.023336 < 1e-3 && abs(flow(0.5) - flow(0.3)) < 1e-12 && flow(0.9) < flow(0.6) && flow(1) == 0)
        #expect(abs(flow(0.5282) - flow(0.5283)) < 1e-6 * flow(0.5), "no step where it chokes")
    }

    @Test func aValveOpensAsHalfASineUpToItsOwnDisc() {
        let valves = twoLitre.valves
        // Two inlets of 32 mm at 0.6: the curtain while the lift is low, the discs (2 x 804 mm²) once the curtain outgrows them.
        let middle = (valves.intakeOpening + valves.intakeClosing) / 2, early = valves.intakeOpening + 0.05
        #expect(abs(valves.intakeArea(at: middle) - 0.6 * 2 * .pi / 4 * 0.032 * 0.032) < 1e-12)
        let curtain = 0.6 * 2 * .pi * 0.032 * 0.0095 * sin(.pi * 0.05 / (valves.intakeClosing - valves.intakeOpening))
        #expect(abs(valves.intakeArea(at: early) - curtain) < 1e-12 && valves.intakeArea(at: valves.intakeClosing) == 0 && valves.exhaustArea(at: 0) == 0)
        // Woschni with the valves open: 6.18 times the mean piston speed (Heywood eq. 12.20).
        #expect(abs(EngineCycle.exchangeGasSpeed(meanPistonSpeed: 10) - 61.8) < 1e-12)
    }

    @Test func twentyFivePointsTakeLessThanASecond() throws {
        // The least processor time of three sweeps on a performance core: what it costs, whatever else the machine runs alongside.
        let (spec, fuel) = (twoLitre, petrol)
        let (points, seconds) = try processorTime(tries: 3) { try EngineBench.sweep(spec, fuel: fuel, speeds: Array(stride(from: 1000.0, through: 7000, by: 250))) }
        #expect(points.count == 25 && seconds < 1, "\(seconds) s; retards \(points.map { ($0.rpm, ($0.sparkRetard * 180 / .pi).rounded()) })")
        #expect(points.allSatisfy { $0.torque.isFinite && $0.torque > 0 }, "\(points.map(\.torque))")
        #expect(points.allSatisfy { (0.7...1.0).contains($0.volumetricEfficiency) && $0.residual < 0.1 }, "\(points.map { ($0.volumetricEfficiency, $0.residual) })")
    }

    @Test func smallValvesChokeTheCylinderAtHighSpeed() throws {
        // One inlet of 36 mm instead of two of 32: past the Mach index of about 0.5 the cylinder fills ever less (Heywood §6.2.3).
        var twoValve = twoLitre
        (twoValve.valves.perCylinder, twoValve.valves.intakeDiameter, twoValve.valves.exhaustDiameter) = (1, 0.036, 0.030)
        (twoValve.valves.intakeLift, twoValve.valves.exhaustLift) = (0.009, 0.008)
        let four = try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [3000, 7000]).map(\.volumetricEfficiency)
        let two = try EngineBench.sweep(twoValve, fuel: petrol, speeds: [3000, 7000]).map(\.volumetricEfficiency)
        #expect((four + two).allSatisfy { (0.6...1.1).contains($0) } && two[1] < 0.9 * two[0] && four[1] > two[1] + 0.1, "four \(four), two \(two)")
    }

    @Test func aClosedThrottlePumpsAndLeavesMoreResidual() throws {
        var throttled = twoLitre
        throttled.intakePressure = 0.5e5
        let open = try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [2000])[0], closed = try EngineBench.sweep(throttled, fuel: petrol, speeds: [2000])[0]
        #expect(closed.pumping < open.pumping && closed.pumping < -0.3e5, "\(closed.pumping) against \(open.pumping) Pa")
        #expect(closed.residual > open.residual && closed.imep < 0.6 * open.imep && closed.efficiency < open.efficiency, "\(closed), \(open)")
    }

    @Test func theWallsSeeAHotterGasMoreOftenAtHigherSpeed() throws {
        // Woschni's coefficient over a whole cycle grows with the piston's speed; the temperature it weighs is that of a flame
        // diluted by the cooler strokes, between 1000 and 1700 K.
        let points = try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [1500, 3000, 6000])
        #expect(points.allSatisfy { (150...700).contains($0.gasFilm) && (1000...1700).contains($0.gasTemperature) }, "\(points.map { ($0.gasFilm, $0.gasTemperature) })")
        #expect(points[0].gasFilm < points[1].gasFilm && points[1].gasFilm < points[2].gasFilm)
    }

    @Test func theBrakeNumbersAgreeWithEachOther() throws {
        let point = try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [3500])[0]
        let swept = twoLitre.geometry.displacement * 4
        #expect(abs(point.power - point.torque * 3500 * .pi / 30) < 1e-9 * point.power)
        #expect(abs(point.bmep - (point.imep - point.fmep)) < 1e-6 && abs(point.torque - point.bmep * swept / (4 * .pi)) < 1e-9 * point.torque)
        #expect(abs(point.specificConsumption * (try petrol.lowerHeatingValue()) * point.efficiency - 1) < 1e-9)
        // The fuel burnt is the air trapped over λ (A/F)s: the filling, the air's density at the inlet and the swept volume.
        let air = point.volumetricEfficiency * 1e5 / (NASA7.gasConstant / ChemAir.molarMass * 300) * swept * 3500 / 120
        #expect(abs(point.specificConsumption * point.power - air / (try petrol.stoichiometricAirFuel())) < 1e-9 * point.specificConsumption * point.power)
    }

    @Test func aTwoLitreFourMakesTheTorqueOfOne() throws {
        // Heywood ch. 15: a naturally aspirated spark-ignition engine at full load, 9.5 to 13 bar of brake mean pressure, 230 to 320 g/kWh.
        let point = try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [4000])[0]
        let grams = point.specificConsumption * 3.6e9
        #expect((9.5e5...13e5).contains(point.bmep) && (230...320).contains(grams) && (0.26...0.36).contains(point.efficiency), "\(point), \(grams) g/kWh")
        #expect(point.warnings.isEmpty, "\(point.warnings)")
        // The spark is set for half the charge to have burnt 8° after the top: the pressure peaks some 10° to 20° after it, near the
        // best torque (Heywood §9.3).
        #expect((degrees(10)...degrees(20)).contains(point.peakAngle), "\(point.peakAngle * 180 / .pi)°")
    }

    @Test func aPoorPetrolForcesTheSparkLater() throws {
        // At 12 : 1, full throttle and 2000 rpm the end gas of 92 ignites by itself before the flame reaches it at the best-torque spark:
        // the spark goes later and the engine makes less than on 98.
        var spec = twoLitre
        spec.geometry.compressionRatio = 12
        let poor = try #require(try EngineBench.sweep(spec, fuel: ChemFuels.named("92")!, speeds: [2000]).first)
        let good = try #require(try EngineBench.sweep(spec, fuel: ChemFuels.named("98")!, speeds: [2000]).first)
        #expect(poor.knockLimited && poor.sparkRetard > good.sparkRetard + degrees(1), "92: \(poor.sparkRetard * 180 / .pi)°, 98: \(good.sparkRetard * 180 / .pi)°")
        #expect(poor.torque < 0.99 * good.torque, "\(poor.torque) against \(good.torque) N·m")
        // At 10 : 1 on 95 the limit is found to half a degree: 10° after best torque at 2000 rpm.
        let usual = try #require(try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [2000]).first)
        #expect(usual.knockLimited && abs(usual.sparkRetard - degrees(10)) < degrees(0.5), "\(usual.sparkRetard * 180 / .pi)°")
        // A fuel no octane number describes is refused in a spark engine; hydrogen, which none stops, is warned of.
        #expect(throws: EngineError.noOctane("diesel")) { try EngineBench.sweep(spec, fuel: ChemFuels.named("diesel")!, speeds: [2000]) }
        let hydrogen = try #require(try EngineBench.sweep(twoLitre, fuel: ChemFuels.named("hydrogen")!, speeds: [3000]).first)
        #expect(!hydrogen.knockLimited && hydrogen.warnings.contains { $0.hasPrefix("hydrogen has no octane number to stop at") }, "\(hydrogen.warnings)")
    }

    @Test func theBenchSaysWhatKnockCosts() throws {
        // 12 : 1 on 92 at 2000 rpm: the cost is the closed work of the trapped charge at best spark less with the spark put back, less the
        // friction its higher peak pressure adds. A K of −50 lifts the octane index of 92 (RON 92, MON 83) past any knock, so the same
        // engine on the same fuel runs at best spark: the difference in torque is the cost within 5 % (3.3 % when this was written), the
        // rest the charge and the blowdown changing with the later burn.
        var spec = twoLitre
        spec.geometry.compressionRatio = 12
        let poor = try #require(try EngineBench.sweep(spec, fuel: ChemFuels.named("92")!, speeds: [2000]).first)
        spec.knockK = -50
        let free = try #require(try EngineBench.sweep(spec, fuel: ChemFuels.named("92")!, speeds: [2000]).first)
        #expect(!free.knockLimited && free.knockCost == 0, "\(free.sparkRetard * 180 / .pi)°")
        #expect(poor.knockLimited && poor.knockCost > 1 && abs(poor.knockCost / (free.torque - poor.torque) - 1) < 0.05, "\(poor.knockCost) against \(free.torque - poor.torque)")
    }

    @Test func aLeanMixtureBurnsLongerOnTheBench() throws {
        // λ 1.2 stretches the 50° burn by (28.08 / 22.70)^(2/3), to 57.6°; hydrogen at λ 1 burns in a quarter of it.
        var lean = twoLitre
        lean.lambda = 1.2
        let stoichiometric = try #require(try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [6000]).first)
        let thin = try #require(try EngineBench.sweep(lean, fuel: petrol, speeds: [6000]).first)
        #expect(abs(stoichiometric.burnDuration - degrees(50)) < 1e-9 && abs(thin.burnDuration - degrees(57.60)) < degrees(0.01), "\(thin.burnDuration * 180 / .pi)°")
        let hydrogen = try #require(try EngineBench.sweep(twoLitre, fuel: ChemFuels.named("hydrogen")!, speeds: [6000]).first)
        #expect(abs(hydrogen.burnDuration - degrees(13.07)) < degrees(0.01), "\(hydrogen.burnDuration * 180 / .pi)°")
    }

    @Test func coldOilCostsTorque() throws {
        // The same engine with its oil at 20 °C rubs harder than at 90 °C; 20W-50 harder than 0W-20 warm.
        var cold = twoLitre
        cold.oilTemperature = 293.15
        var thin = twoLitre
        thin.oil = EngineOil.named("0W-20")!
        var thick = twoLitre
        thick.oil = EngineOil.named("20W-50")!
        let points = try [twoLitre, cold, thin, thick].map { try #require(try EngineBench.sweep($0, fuel: petrol, speeds: [5000]).first) }
        #expect(points[1].fmep > 1.4 * points[0].fmep && points[1].torque < points[0].torque, "\(points.map(\.fmep))")
        #expect(points[2].fmep < points[0].fmep && points[0].fmep < points[3].fmep, "\(points.map(\.fmep))")
    }

    @Test func limitsAreWarnedOf() throws {
        var long = twoLitre
        long.geometry.stroke = 0.1
        long.pressureLimit = 40e5
        let point = try EngineBench.sweep(long, fuel: petrol, speeds: [7600])[0]
        #expect(point.warnings.contains { $0.contains("mean piston speed 25.3 m/s") }, "\(point.warnings)")
        #expect(point.warnings.contains { $0.hasPrefix("peak pressure") }, "\(point.warnings)")
    }
}

/// Where there is no air the bench has nothing to burn.
@Suite struct EngineNoAirTests {
    @Test func anAirBreatherWillNotRunInSpace() {
        let degrees = { (value: Double) in value * .pi / 180 }
        let spec = EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 100, intakeTemperature: 250, exhaustPressure: 100, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 140e5)
        #expect(throws: EngineError.noAir) { try EngineBench.sweep(spec, fuel: ChemFuels.named("95")!, speeds: [3000]) }
    }
}

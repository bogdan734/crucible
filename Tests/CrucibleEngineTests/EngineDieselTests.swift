import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// Compression ignition: Hardenberg and Hase's delay, Watson's share burnt at once, and what the cetane number changes
/// (`docs/research/2026-11-12-fuels-note.md` §2).
@Suite struct EngineDieselTests {
    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    @Test func hardenbergHaseGivesTheNoteDelays() {
        // At 8 m/s: 900 K and 50 bar give 3.50°, 3.25° and 2.99° for cetane 40, 51 and 70; 750 K and 30 bar give 6.33°, 5.40° and 4.48°.
        for (temperature, pressure, delays) in [(900.0, 50e5, [3.50, 3.25, 2.99]), (750, 30e5, [6.33, 5.40, 4.48])] {
            for (cetane, wanted) in zip([40.0, 51, 70], delays) {
                let delay = EngineDiesel.delay(cetane: cetane, pressure: pressure, temperature: temperature, meanPistonSpeed: 8) * 180 / .pi
                #expect(abs(delay / wanted - 1) < 0.005, "cetane \(cetane) at \(temperature) K: \(delay)°")
            }
        }
    }

    @Test func aTwoPartBurnEndsAtItsEfficiency() {
        // 30 % burnt at once over 0.1 rad, the rest over 1 rad: once both are done, 0.98 of the charge; when the quick part is done,
        // 0.98 (0.3 + 0.7 · 0.005022) of it.
        let burn = EngineCombustion(start: 0, duration: 1, efficiency: 0.98, premixedShare: 0.3, premixedDuration: 0.1)
        #expect(abs(burn.burnt(at: 2) - 0.98) < 1e-12 && abs(burn.burnt(at: 0.1) - 0.98 * (0.3 + 0.7 * 0.0050222)) < 1e-6, "\(burn.burnt(at: 0.1))")
    }

    @Test func watsonsShareBurntAtOnceGrowsWithTheDelay() {
        // 1 − 0.926 φ^0.37 / τ^0.26, τ in ms: at φ 0.67, 0.80 ms gives 0.154; a short delay leaves none.
        #expect(abs(EngineDiesel.premixedShare(phi: 0.67, delay: 0.8e-3) - 0.1538) < 1e-4)
        #expect(EngineDiesel.premixedShare(phi: 0.67, delay: 0.1e-3) == 0)
    }

    /// A two-litre four of 81 × 95.5 mm at 16 : 1, four valves a cylinder, at λ 1.6, injecting 6° before the top.
    private var diesel: EngineSpec {
        var spec = EngineSpec(
            geometry: EngineGeometry(bore: 0.081, stroke: 0.0955, rod: 0.144, compressionRatio: 16), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(8), intakeClosesAfterBottom: degrees(35), exhaustOpensBeforeBottom: degrees(45),
                exhaustClosesAfterTop: degrees(8), intakeDiameter: 0.027, exhaustDiameter: 0.024, intakeLift: 0.008, exhaustLift: 0.008,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 320, exhaustPressure: 1.05e5, lambda: 1.6, delivery: .direct, burnDuration: degrees(60),
            combustionEfficiency: 0.98, wallTemperature: 450, frictionScale: 1, pressureLimit: 160e5)
        spec.ignition = .compression
        spec.injectionTiming = degrees(6)
        return spec
    }

    private func fuel(cetane: Double) -> ChemFuel {
        var fuel = ChemFuels.named("diesel")!
        fuel.ratings.cetane = cetane
        return fuel
    }

    /// The same engine cold, its charge at 280 K and walls at 350 K, at 15 : 1, injecting `injection` degrees before the top.
    private func cold(ratio: Double = 15, injection: Double = 12) -> EngineSpec {
        var spec = diesel
        spec.geometry.compressionRatio = ratio
        spec.intakeTemperature = 280
        spec.wallTemperature = 350
        spec.injectionTiming = degrees(injection)
        return spec
    }

    @Test func aHigherCetaneShortensTheDelayAndSoftensTheFirstRise() throws {
        // Warm at 16 : 1 the delay is short and none of the fuel burns at once; cold, cetane 40 waits about 4° and burns a share of
        // its fuel at once, cetane 70 under 3° and hardly any: the first rise of pressure is much steeper on 40.
        let warm = try #require(try EngineBench.sweep(diesel, fuel: fuel(cetane: 51), speeds: [1000]).first)
        #expect(warm.ignitionDelay < degrees(2.5) && warm.torque > 0 && !warm.knockLimited && warm.sparkRetard == 0, "\(warm.ignitionDelay * 180 / .pi)°")
        let slow = try #require(try EngineBench.sweep(cold(), fuel: fuel(cetane: 40), speeds: [1000]).first)
        let quick = try #require(try EngineBench.sweep(cold(), fuel: fuel(cetane: 70), speeds: [1000]).first)
        #expect(slow.ignitionDelay > quick.ignitionDelay + degrees(1), "\(slow.ignitionDelay * 180 / .pi)° against \(quick.ignitionDelay * 180 / .pi)°")
        #expect(slow.pressureRise > 2 * quick.pressureRise, "\(slow.pressureRise / 1e5 * .pi / 180) against \(quick.pressureRise / 1e5 * .pi / 180) bar/°")
    }

    @Test func aFuelWithoutACetaneNumberOrAPortedDieselIsRefused() throws {
        #expect(throws: EngineError.noCetane("95")) { try EngineBench.sweep(diesel, fuel: ChemFuels.named("95")!, speeds: [2000]) }
        var ported = diesel
        ported.delivery = .port
        #expect(throws: EngineError.portedCompression) { try EngineBench.sweep(ported, fuel: fuel(cetane: 51), speeds: [2000]) }
        // Cold at 14 : 1 and injected 25° before the top into a cooler charge, cetane 40 would light far past the top: it misfires, and
        // cetane 70 still runs; at 8 : 1 the charge never reaches the pressure the delay needs.
        let late = try #require(try EngineBench.sweep(cold(ratio: 14, injection: 25), fuel: fuel(cetane: 40), speeds: [800]).first)
        #expect(late.torque < 0 && late.warnings.contains { $0.hasPrefix("it misfires: the fuel would light") }, "\(late.torque), \(late.warnings)")
        // Nothing burns, so the gas the cylinder keeps is burnt only as far as the exchange counts what the exhaust pushes back as burnt.
        #expect(late.residual < 0.03, "\(late.residual)")
        let lit = try #require(try EngineBench.sweep(cold(ratio: 14, injection: 25), fuel: fuel(cetane: 70), speeds: [800]).first)
        #expect(lit.torque > 0 && lit.warnings.isEmpty, "\(lit.torque), \(lit.warnings)")
        let low = try #require(try EngineBench.sweep(cold(ratio: 8, injection: 30), fuel: fuel(cetane: 70), speeds: [800]).first)
        #expect(low.warnings.contains { $0.hasPrefix("it misfires: the charge is pressed to no more than 12.4 bar") }, "\(low.warnings)")
    }
}

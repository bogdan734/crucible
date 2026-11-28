import Foundation
import Testing

@testable import CrucibleDrone

/// A pack of cells by Tremblay's generic model, against the points it was built from.
@Suite struct BatteryTests {
    /// Four cells of 5 A·h, 0.02 Ω in all, their curve taken at 5 A.
    private func pack() throws -> Battery {
        try Battery(cells: 4, capacity: 5, resistance: 0.02, curve: Battery.lithiumPolymer(capacity: 5), ratedCurrent: 5)
    }

    @Test func theCurvePassesThroughItsPoints() throws {
        let battery = try pack()
        // Full, and at the nominal point, exactly, at the rated current; at the end of the exponential zone within the exponential's
        // last twentieth, e^−3 of A.
        #expect(abs(battery.voltage(current: 5, drawn: 0) - 4 * 4.2) < 1e-12 && abs(battery.voltage(current: 5, drawn: 4.5) - 4 * 3.7) < 1e-12)
        #expect(abs(battery.voltage(current: 5, drawn: 0.5) - 4 * 3.95) < 4 * 0.25 * exp(-3) + 1e-9, "\(battery.voltage(current: 5, drawn: 0.5))")
        // With no current, a cell's share of the pack's resistance gives back what the rated current took: 4.2 V + 0.005 Ω · 5 A.
        #expect(abs(battery.voltage(current: 0, drawn: 0) / 4 - (4.2 + 0.005 * 5)) < 1e-12)
        // Tremblay's constants: A = 4.2 − 3.95, B = 3 / 0.5 A·h, K from the nominal point, E₀ from the full one.
        #expect(abs(battery.exponential - 0.25) < 1e-15 && abs(battery.decay - 6) < 1e-12)
        let polarisation = (4.2 - 3.7 + 0.25 * (exp(-6 * 4.5) - 1)) * 0.5 / 4.5
        #expect(abs(battery.polarisation - polarisation) < 1e-15 && abs(battery.constant - (4.2 + polarisation + 0.005 * 5 - 0.25)) < 1e-15)
        // It falls all the way, and steeply at the end: the last tenth loses more than the middle eight.
        let curve = stride(from: 0.0, through: 4.95, by: 0.05).map { battery.voltage(current: 5, drawn: $0) }
        #expect(zip(curve, curve.dropFirst()).allSatisfy { $0 > $1 })
        #expect(battery.voltage(current: 5, drawn: 4.5) - battery.voltage(current: 5, drawn: 4.99) > battery.voltage(current: 5, drawn: 0.5) - battery.voltage(current: 5, drawn: 4.5))
        // Empty it gives what is left of a cell's constant, and never more than its capacity is drawn on.
        #expect(battery.voltage(current: 5, drawn: 10) == battery.voltage(current: 5, drawn: 4.995))
    }

    @Test func currentSagsTheVoltageAndDrainsTheCharge() throws {
        var battery = try pack()
        // 20 A take 0.4 V more than nothing does: the pack's 0.02 Ω.
        #expect(abs(battery.voltage(current: 0) - battery.voltage(current: 20) - 0.4) < 1e-12)
        // 10 A for half an hour draw 5 A·h: all of it.
        #expect(battery.charge == 1 && battery.drawn == 0)
        battery.draw(10, for: 900)
        #expect(abs(battery.drawn - 2.5) < 1e-12 && abs(battery.charge - 0.5) < 1e-12)
        #expect(battery.voltage(current: 5) == battery.voltage(current: 5, drawn: 2.5))
        battery.draw(10, for: 900)
        #expect(abs(battery.charge) < 1e-12)
    }

    @Test func aBatteryThatCannotBeIsRefused() {
        let curve = Battery.lithiumPolymer(capacity: 5)
        #expect(throws: Battery.Problem("a battery is a cell or more of a capacity above nought")) { try Battery(cells: 0, capacity: 5, resistance: 0.02, curve: curve, ratedCurrent: 5) }
        #expect(throws: Battery.Problem("a battery is a cell or more of a capacity above nought")) { try Battery(cells: 4, capacity: 0, resistance: 0.02, curve: curve, ratedCurrent: 5) }
        #expect(throws: Battery.Problem("a battery is a cell or more of a capacity above nought")) { try Battery(cells: 4, capacity: 5, resistance: -1, curve: curve, ratedCurrent: 5) }
        let refusal = Battery.Problem("a cell's curve falls from full through the end of its exponential zone to its nominal point, before its capacity")
        for bad in [
            Battery.Curve(full: 4.2, exponentialCharge: 0, exponentialVoltage: 3.95, nominalCharge: 4.5, nominalVoltage: 3.7),
            Battery.Curve(full: 4.2, exponentialCharge: 4.6, exponentialVoltage: 3.95, nominalCharge: 4.5, nominalVoltage: 3.7),
            Battery.Curve(full: 4.2, exponentialCharge: 0.5, exponentialVoltage: 3.95, nominalCharge: 5, nominalVoltage: 3.7),
            Battery.Curve(full: 3.9, exponentialCharge: 0.5, exponentialVoltage: 3.95, nominalCharge: 4.5, nominalVoltage: 3.7),
            Battery.Curve(full: 4.2, exponentialCharge: 0.5, exponentialVoltage: 3.6, nominalCharge: 4.5, nominalVoltage: 3.7),
        ] {
            #expect(throws: refusal) { try Battery(cells: 4, capacity: 5, resistance: 0.02, curve: bad, ratedCurrent: 5) }
        }
    }
}

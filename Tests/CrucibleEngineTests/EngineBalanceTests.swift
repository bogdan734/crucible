import Foundation
import Testing

@testable import CrucibleEngine

/// The shaking forces and moments of the pistons, first and second order, and when the cylinders fire: the textbook results.
@Suite struct EngineBalanceTests {
    private let geometry = EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10)
    private let spacing = 0.09

    /// m r ω² for half a kilogram going up and down at 6000 rpm.
    private var unit: Double { 0.5 * 0.043 * pow(6000 * .pi / 30, 2) }
    private var ratio: Double { 0.043 / 0.143 }

    private func balance(_ kind: EngineLayout.Kind, _ count: Int, bank degrees: Double = 0) throws -> EngineBalance {
        let layout = try EngineLayout.standard(kind, cylinders: count, bankAngle: degrees * .pi / 180, spacing: spacing)
        return EngineBalance(layout: layout, geometry: geometry, reciprocatingMass: 0.5, rpm: 6000)
    }

    private func nil_(_ value: Double) -> Bool { abs(value) < 1e-9 * unit }

    @Test func anInlineFourShakesOnlyAtTwiceItsSpeed() throws {
        let four = try balance(.inline, 4)
        #expect(nil_(four.primaryForce) && nil_(four.primaryMoment) && nil_(four.secondaryMoment), "\(four)")
        #expect(abs(four.secondaryForce - 4 * unit * ratio) / (4 * unit * ratio) < 1e-9, "\(four)")
    }

    @Test func anInlineSixAndAnInlineEightAreBalancedInBothOrders() throws {
        for count in [6, 8] {
            let even = try balance(.inline, count)
            #expect(nil_(even.primaryForce) && nil_(even.primaryMoment) && nil_(even.secondaryForce) && nil_(even.secondaryMoment), "\(count): \(even)")
        }
    }

    @Test func anInlineThreeRocksInBothOrders() throws {
        let three = try balance(.inline, 3)
        #expect(nil_(three.primaryForce) && nil_(three.secondaryForce), "\(three)")
        #expect(abs(three.primaryMoment - 3.0.squareRoot() * unit * spacing) / (unit * spacing) < 1e-9, "\(three)")
        #expect(abs(three.secondaryMoment - 3.0.squareRoot() * unit * ratio * spacing) / (unit * spacing) < 1e-9, "\(three)")
    }

    @Test func anInlineFiveRocksLittleOnceATurnAndMoreTwice() throws {
        // Taylor's table of balance (The Internal Combustion Engine in Theory and Practice, vol. 2), as remembered: a five on the crank
        // that fires 1-2-4-5-3 leaves couples of 0.449 m r ω² s and 4.98 (r/l) m r ω² s.
        let five = try balance(.inline, 5)
        #expect(nil_(five.primaryForce) && nil_(five.secondaryForce), "\(five)")
        #expect(abs(five.primaryMoment / (unit * spacing) - 0.449) < 5e-4 && abs(five.secondaryMoment / (unit * ratio * spacing) - 4.98) < 5e-3, "\(five)")
    }

    @Test func aCrossPlaneVEightLeavesOnlyAFirstOrderCouple() throws {
        let eight = try balance(.vee, 8, bank: 90)
        #expect(nil_(eight.primaryForce) && nil_(eight.secondaryForce) && nil_(eight.secondaryMoment), "\(eight)")
        #expect(abs(eight.primaryMoment - 10.0.squareRoot() * unit * spacing) / (unit * spacing) < 1e-9, "a rotating couple of √10 m r ω² s: \(eight)")
    }

    @Test func aFlatFourRocksAtTwiceItsSpeed() throws {
        let flat = try balance(.boxer, 4)
        #expect(nil_(flat.primaryForce) && nil_(flat.primaryMoment) && nil_(flat.secondaryForce), "\(flat)")
        #expect(abs(flat.secondaryMoment - 2 * unit * ratio * spacing) / (unit * spacing) < 1e-9, "\(flat)")
    }

    @Test func theCylindersFireAsEvenlyAsTheCrankAllows() throws {
        func intervals(_ kind: EngineLayout.Kind, _ count: Int, bank degrees: Double = 0) throws -> [Double] {
            let angles = try EngineLayout.standard(kind, cylinders: count, bankAngle: degrees * .pi / 180, spacing: spacing).firingAngles().sorted()
            return zip(angles, angles.dropFirst() + [angles[0] + 4 * .pi]).map { ($1 - $0) * 180 / .pi }
        }
        let even: [(EngineLayout.Kind, Int, Double, Double)] = [
            (.inline, 3, 0, 240), (.inline, 4, 0, 180), (.inline, 5, 0, 144), (.inline, 6, 0, 120), (.inline, 8, 0, 90),
            (.vee, 6, 60, 120), (.vee, 6, 90, 120), (.vee, 8, 90, 90), (.vee, 12, 60, 60), (.boxer, 4, 0, 180), (.boxer, 6, 0, 120),
        ]
        for (kind, count, bank, wanted) in even {
            let found = try intervals(kind, count, bank: bank)
            #expect(found.allSatisfy { abs($0 - wanted) < 1e-9 }, "\(kind) \(count) at \(bank)°: \(found)")
        }
        // A 90° twin on one crank pin cannot fire evenly: 270° and 450°, as the Italians build it.
        #expect(try intervals(.vee, 2, bank: 90).sorted().map { $0.rounded() } == [270, 450])
    }

    @Test func aLayoutThatIsNotBuiltIsRefused() {
        #expect(throws: EngineLayout.Problem("a vee needs an even count of 2, 6, 8 or 12 cylinders")) { try EngineLayout.standard(.vee, cylinders: 5, bankAngle: 1, spacing: 0.1) }
        #expect(throws: EngineLayout.Problem("an inline engine has 1 to 6 or 8 cylinders")) { try EngineLayout.standard(.inline, cylinders: 7, bankAngle: 0, spacing: 0.1) }
        #expect(throws: EngineLayout.Problem("a boxer has 2, 4 or 6 cylinders")) { try EngineLayout.standard(.boxer, cylinders: 8, bankAngle: 0, spacing: 0.1) }
    }
}

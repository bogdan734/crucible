import Foundation
import Testing

@testable import CrucibleCAD

/// The search for how far to move a face for the force against it to come to the force asked, on force curves of known shape; no FreeCAD.
@Suite struct CADPressTests {
    /// Searches as the engine does, from its first try, on a force that is `curve` of the travel past the touch, both in N and mm: where it
    /// ends, after how many tries, and the largest step it took past the touch, as a ratio.
    private func search(target: Double, clearance: Double, first: Double, curve: (Double) -> Double) -> (travel: Double, tries: Int, step: Double) {
        var tried: [(travel: Double, force: Double)] = [], travel = first, step = 1.0
        for tries in 1...CADPress.tries {
            let force = curve(travel - clearance)
            if abs(force / target - 1) <= CADPress.tolerance { return (travel, tries, step) }
            tried.append((travel, force))
            let next = CADPress.nextTravel(target: target, clearance: clearance, tried: tried)
            step = max(step, (next - clearance) / (travel - clearance), (travel - clearance) / (next - clearance))
            travel = next
        }
        return (travel, .max, step)
    }

    @Test func aBallOnAPlateIsFoundInThreeTries() {
        // Hertz, steel on steel, R 10 mm: F = 4/3 E* √R d^(3/2), E* = 210 000 / (2 (1 - 0.3²)) N/mm²; 1400 N at d = 0.02023 mm.
        let modulus = 210_000 / (2 * (1 - 0.09))
        let found = search(target: 1400, clearance: 0, first: 0.1) { 4.0 / 3 * modulus * 10.0.squareRoot() * pow($0, 1.5) }
        #expect(found.tries <= 3, "\(found)")
        #expect(abs(found.travel / pow(1400 * 3 / (4 * modulus * 10.0.squareRoot()), 2.0 / 3) - 1) < CADPress.tolerance, "\(found)")
    }

    @Test func aFlatFaceComesDownInStepsOfTenAtMost() {
        // A block of 10 x 10 mm pressed flat on a plate, 0.01 mm above it: 4 kN for each micrometre; 1 kN asked, 360 kN met first.
        let found = search(target: 1000, clearance: 0.01, first: 0.1) { 4e6 * $0 }
        #expect(found.tries <= 4 && found.step <= CADPress.reach * (1 + 1e-12), "\(found)")
        #expect(abs(found.travel - 0.01025) < 0.01025 * CADPress.tolerance, "\(found)")
    }

    @Test func aSoftPartIsFollowedUpInStepsOfTenAtMost() {
        // Rubber-soft: 5 N for each mm; 1 kN asked, 0.45 N met first.
        let found = search(target: 1000, clearance: 0.01, first: 0.1) { 5 * $0 }
        #expect(found.tries <= 5 && found.step <= CADPress.reach * (1 + 1e-12), "\(found)")
    }

    @Test func aFaceThatLandsPastTheBallIsFoundWithinTheTries() {
        // Hertz until 0.02 mm, where a flat face lands and the force grows straight, ten times as steeply as the ball's did there;
        // 1.1 times the force at the landing is asked, just past it, where a power through two tries on either side of it misleads
        // and only the tries that fell short and went past keep the search near (9 tries; without them it never gets there).
        let modulus = 210_000 / (2 * (1 - 0.09)), k = 4.0 / 3 * modulus * 10.0.squareRoot()
        let landed = k * pow(0.02, 1.5), steeper = 10 * 1.5 * k * 0.02.squareRoot()
        let found = search(target: 1.1 * landed, clearance: 0, first: 0.1) { $0 < 0.02 ? k * pow($0, 1.5) : landed + steeper * ($0 - 0.02) }
        #expect(found.tries <= CADPress.tries, "\(found)")
        #expect(abs(found.travel - (0.02 + 0.1 * landed / steeper)) < 1e-5, "\(found)")
    }

    @Test func aFlatFaceShortOfTheForceIsFoundAtTheNextTry() {
        // 5 N for each micrometre past 0.01 mm: 450 N met first, and the force straight in the travel is exactly what it is.
        let found = search(target: 1000, clearance: 0.01, first: 0.1) { 5000 * $0 }
        #expect(found.tries == 2 && abs(found.travel - 0.21) < 1e-12, "\(found)")
    }

    @Test func aBallOnASpringyPlateIsFoundToo() {
        // Hertz in series with the plate bending: d = (F / k)^(2/3) + F / s, neither a power of the other, the force read back by bisection.
        let modulus = 210_000 / (2 * (1 - 0.09)), k = 4.0 / 3 * modulus * 10.0.squareRoot(), s = 1e5
        func force(_ d: Double) -> Double {
            var (low, high) = (0.0, k * pow(max(d, 0), 1.5))
            for _ in 0..<200 {
                let mid = (low + high) / 2
                if pow(mid / k, 2.0 / 3) + mid / s < d { low = mid } else { high = mid }
            }
            return (low + high) / 2
        }
        let found = search(target: 1400, clearance: 0, first: 0.1, curve: force)
        #expect(found.tries <= 5, "\(found)")
        #expect(abs(force(found.travel) / 1400 - 1) <= CADPress.tolerance, "\(found)")
    }
}

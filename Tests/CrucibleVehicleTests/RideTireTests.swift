import Foundation
import Testing
import simd

@testable import CrucibleVehicle

/// The stand-in tyre against the Magic Formula's own numbers in Chrono's sedan file.
@Suite struct RideTireTests {
    @Test func itsPeaksAndSlopesAreTheFilesAtItsLoad() {
        // At 4850 N, unscaled: the most it pulls along is 1.1739 of the load, across 1.0489; along it starts at 22.303 N of pull
        // for each newton of load and unit slip, across at 21.92 × 4850 × sin(2 atan(1 / 2.0012)) N a radian.
        let tire = RideTire(scale: 1), load = 4850.0, peak = tire.peakSlip(load: load)
        #expect(abs(tire.pull(load: load, slip: peak, angle: 0).x / (1.1739 * load) - 1) < 1e-6 && peak > 0.05 && peak < 0.2, "\(peak)")
        let most = stride(from: 0.0, through: 0.5, by: 0.001).map { tire.pull(load: load, slip: 0, angle: $0).y }.max() ?? 0
        #expect(abs(most / (1.0489 * load) - 1) < 1e-4, "\(most)")
        #expect(abs(tire.pull(load: load, slip: 1e-6, angle: 0).x / 1e-6 / (22.303 * load) - 1) < 1e-3)
        #expect(abs(tire.pull(load: load, slip: 0, angle: 1e-6).y / 1e-6 / (21.92 * load * sin(2 * atan(1 / 2.0012))) - 1) < 1e-3)
        // Backwards and to the right the same, the other way.
        #expect(tire.pull(load: load, slip: -0.05, angle: -0.03) == -tire.pull(load: load, slip: 0.05, angle: 0.03))
    }

    @Test func itGripsLessForEachNewtonAsItIsLoaded() {
        // At twice its load it grips 1 − 0.16395 as hard along for each newton, 1 − 0.18033 across; scaled, in proportion.
        let tire = RideTire(scale: 1), load = 9700.0, peak = tire.peakSlip(load: load)
        #expect(abs(tire.pull(load: load, slip: peak, angle: 0).x / (1.1739 * (1 - 0.16395) * load) - 1) < 1e-6)
        let most = stride(from: 0.0, through: 0.5, by: 0.001).map { tire.pull(load: load, slip: 0, angle: $0).y }.max() ?? 0
        #expect(abs(most / (1.0489 * (1 - 0.18033) * load) - 1) < 1e-4)
        // Its slip stiffness at twice the load, (22.303 + 0.48896) e^0.21253 N a newton, and past its peak, at a slip of a half, the
        // curve as the file bends it there, E = 0.46403 + 0.25022 + 0.067842.
        let stiffness = (22.303 + 0.48896) * exp(0.21253) * load
        #expect(abs(tire.pull(load: load, slip: 1e-6, angle: 0).x / 1e-6 / stiffness - 1) < 1e-3)
        let (d, b, e) = (1.1739 * (1 - 0.16395) * load, stiffness / (1.6411 * 1.1739 * (1 - 0.16395) * load), 0.46403 + 0.25022 + 0.067842)
        let past = d * sin(1.6411 * atan(b * 0.5 - e * (b * 0.5 - atan(b * 0.5))))
        #expect(abs(tire.pull(load: load, slip: 0.5, angle: 0).x / past - 1) < 1e-9)
        let weaker = RideTire(scale: 0.8)
        #expect(abs(weaker.pull(load: load, slip: weaker.peakSlip(load: load), angle: 0).x / tire.pull(load: load, slip: peak, angle: 0).x - 0.8) < 1e-9)
        #expect(tire.pull(load: 0, slip: 0.1, angle: 0.1) == SIMD2())
    }

    @Test func slippingBothWaysItPullsRoundAnEllipse() {
        // Each slip at its peak's share cos θ and sin θ: the pull lies on the ellipse whose axes are the two peaks.
        let tire = RideTire(scale: 1), load = 4850.0, along = tire.peakSlip(load: load)
        let across = stride(from: 0.0, through: 0.5, by: 0.0001).max { tire.pull(load: load, slip: 0, angle: $0).y < tire.pull(load: load, slip: 0, angle: $1).y } ?? 0
        for theta in stride(from: 0.1, to: 1.5, by: 0.2) {
            let force = tire.pull(load: load, slip: along * cos(theta), angle: across * sin(theta))
            let onEllipse = pow(force.x / (1.1739 * load), 2) + pow(force.y / (1.0489 * load), 2)
            #expect(abs(onEllipse - 1) < 1e-3, "\(theta) \(onEllipse)")
        }
    }
}

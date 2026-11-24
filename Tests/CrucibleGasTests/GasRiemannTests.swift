import Foundation
import Testing

@testable import CrucibleGas

/// Two gases let go against each other, against the solutions in Toro's book (his table 4.3), γ 1.4.
@Suite struct GasRiemannTests {
    private typealias State = GasRiemann.State

    private func tube(_ left: (Double, Double, Double), _ right: (Double, Double, Double)) throws -> GasRiemann {
        try GasRiemann(
            left: State(density: left.0, velocity: left.1, pressure: left.2), right: State(density: right.0, velocity: right.1, pressure: right.2), gamma: 1.4)
    }

    private func close(_ state: State, _ density: Double, _ velocity: Double, _ pressure: Double, within tolerance: Double = 2e-5) -> Bool {
        abs(state.density / density - 1) < tolerance && abs(state.velocity - velocity) < tolerance * max(1, abs(velocity)) && abs(state.pressure / pressure - 1) < tolerance
    }

    @Test func sodsTubeIsTorosFirstTest() throws {
        // Gas at 1, 0, 1 against gas at 0.125, 0, 0.1: between the waves p 0.30313 and u 0.92745; behind the fan, which runs from
        // −1.18322 to −0.07027, the density is 0.42632; behind the shock, which runs at 1.75216, 0.26557.
        let sod = try tube((1, 0, 1), (0.125, 0, 0.1))
        #expect(abs(sod.pressure - 0.303130) < 1e-6 && abs(sod.velocity - 0.927453) < 1e-6)
        #expect(abs(sod.rightFront - 1.752156) < 1e-6 && abs(sod.leftFront + 1.183216) < 1e-6, "\(sod.rightFront) \(sod.leftFront)")
        #expect(sod.state(at: -1.184) == sod.left && sod.state(at: 1.753) == sod.right)
        #expect(close(sod.state(at: -1.183), 1, 0, 1, within: 1e-3) && sod.state(at: -1.183) != sod.left, "the fan's head")
        // Inside the fan, on the ray −0.5: 0.60294, 0.56935, 0.49247.
        #expect(close(sod.state(at: -0.5), 0.602938, 0.569347, 0.492472), "\(sod.state(at: -0.5))")
        for ray in [-0.0702, 0, 0.927] { #expect(close(sod.state(at: ray), 0.426319, 0.927453, 0.303130), "\(ray): \(sod.state(at: ray))") }
        for ray in [0.928, 1.5, 1.752] { #expect(close(sod.state(at: ray), 0.265574, 0.927453, 0.303130), "\(ray): \(sod.state(at: ray))") }
    }

    @Test func fansAndStrongShocksAreToros() throws {
        // His second test, two fans that part: p 0.00189, u 0, the density 0.02185 on both sides. His third, a blast: p 460.894,
        // u 19.5975, 0.57506 behind the fan and 5.99924 behind the shock. His fifth, two shocks: p 1691.64, u 8.68975, 14.2823 and 31.0426.
        let parting = try tube((1, -2, 0.4), (1, 2, 0.4))
        #expect(abs(parting.pressure - 0.00189387) < 1e-7 && abs(parting.velocity) < 1e-12)
        #expect(abs(parting.state(at: -0.01).density - 0.0218521) < 1e-6 && abs(parting.state(at: 0.01).density - 0.0218521) < 1e-6)
        let blast = try tube((1, 0, 1000), (1, 0, 0.01))
        #expect(abs(blast.pressure / 460.894 - 1) < 1e-5 && abs(blast.velocity / 19.5975 - 1) < 1e-5)
        #expect(abs(blast.state(at: 19.59).density / 0.575062 - 1) < 1e-5 && abs(blast.state(at: 19.60).density / 5.99924 - 1) < 1e-5)
        let shocks = try tube((5.99924, 19.5975, 460.894), (5.99242, -6.19633, 46.0950))
        #expect(abs(shocks.pressure / 1691.65 - 1) < 1e-5 && abs(shocks.velocity / 8.68977 - 1) < 1e-5, "\(shocks.pressure) \(shocks.velocity)")
        #expect(abs(shocks.state(at: 8.68).density / 14.2823 - 1) < 1e-5 && abs(shocks.state(at: 8.70).density / 31.0426 - 1) < 1e-5)
    }

    @Test func aTubeSeenInAMirrorIsTheSameTube() throws {
        // Sod's tube turned round: the same pressure, the velocity the other way, each ray's gas on the ray opposite.
        let (sod, turned) = (try tube((1, 0, 1), (0.125, 0, 0.1)), try tube((0.125, 0, 0.1), (1, 0, 1)))
        #expect(abs(turned.pressure - sod.pressure) < 1e-12 && abs(turned.velocity + sod.velocity) < 1e-12)
        #expect(abs(turned.leftFront + sod.rightFront) < 1e-12 && abs(turned.rightFront + sod.leftFront) < 1e-12)
        for ray in [-1.5, -1.0, -0.5, 0.3, 0.95, 1.2, 1.8] {
            let (here, there) = (sod.state(at: ray), turned.state(at: -ray))
            #expect(abs(here.density - there.density) < 1e-12 && abs(here.velocity + there.velocity) < 1e-12 && abs(here.pressure - there.pressure) < 1e-12, "\(ray)")
        }
    }

    @Test func gasesThatPartTooFastLeaveAVacuum() throws {
        // Each gas can follow at 2a / (γ − 1) = 5.92 at most: parted at 6 each way they leave a vacuum; at 5.9 they do not.
        #expect(throws: GasDynamics.Problem("the two gases part faster than they can fill the gap: a vacuum opens between them")) { try tube((1, -6, 1), (1, 6, 1)) }
        #expect(try tube((1, -5.9, 1), (1, 5.9, 1)).pressure < 1e-6)
    }
}

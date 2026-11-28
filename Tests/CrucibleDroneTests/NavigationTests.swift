import Foundation
import Testing
import simd

@testable import CrucibleDrone

/// Instruments with their noise, and a navigator that makes a state of them, against the true state.
@Suite struct NavigationTests {
    @Test func theInstrumentsReadTheirSpreadAndTheirBias() {
        // A body still and level: the gyroscope reads its bias, the accelerometer gravity up plus its bias, each with its spread;
        // the satellites, the barometer and the compass spread round the truth as set.
        var instruments = Instruments(seed: 7)
        let still = Multicopter.State(speeds: [])
        var (rates, forces, places, heights, headings) = ([SIMD3<Double>](), [SIMD3<Double>](), [SIMD3<Double>](), [Double](), [Double]())
        for _ in 0..<20000 {
            let read = instruments.inertial(still, acceleration: SIMD3())
            rates.append(read.rates)
            forces.append(read.force)
            places.append(instruments.satellites(still).position)
            heights.append(instruments.barometer(still))
            headings.append(instruments.compass(still))
        }
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
        func spread(_ v: [Double]) -> Double {
            let middle = mean(v)
            return (v.map { ($0 - middle) * ($0 - middle) }.reduce(0, +) / Double(v.count)).squareRoot()
        }
        let s = instruments.spreads
        #expect(abs(mean(rates.map(\.x)) - s.gyroBias.x) < 1e-4 && abs(spread(rates.map(\.y)) / s.gyro - 1) < 0.03)
        #expect(abs(mean(forces.map(\.z)) - 9.80665 - s.accelerometerBias.z) < 2e-3 && abs(spread(forces.map(\.x)) / s.accelerometer - 1) < 0.03)
        #expect(abs(mean(places.map(\.x))) < 0.03 && abs(spread(places.map(\.x)) / s.across - 1) < 0.03 && abs(spread(places.map(\.z)) / s.up - 1) < 0.03)
        #expect(abs(spread(heights) / s.barometer - 1) < 0.03 && abs(spread(headings) / s.compass - 1) < 0.03 && abs(mean(headings)) < 1e-3)
        // The same seed reads the same.
        var again = Instruments(seed: 7)
        #expect(again.inertial(still, acceleration: SIMD3()).rates == Instruments(seed: 7).inertialFirst(still))
    }

    /// The navigator fed `seconds` of readings of a body held in `state`: inertial at 250 Hz, satellites and compass at 10, barometer
    /// at 50, none of the satellites while `blind` says so.
    private func navigate(_ state: Multicopter.State, seconds: Double, blind: (Double) -> Bool = { _ in false }, from start: Multicopter.State? = nil)
        -> [(Double, Multicopter.State)]
    {
        var (instruments, navigator) = (Instruments(seed: 11), Navigator(start: start ?? Multicopter.State(speeds: [])))
        var track: [(Double, Multicopter.State)] = []
        for tick in 0..<Int((seconds * 250).rounded()) {
            let read = instruments.inertial(state, acceleration: SIMD3())
            navigator.predict(rates: read.rates, force: read.force, seconds: 0.004)
            if tick % 25 == 0 && !blind(Double(tick) * 0.004) {
                let fix = instruments.satellites(state)
                navigator.satellites(position: fix.position, velocity: fix.velocity)
                navigator.compass(heading: instruments.compass(state))
            }
            if tick % 5 == 0 { navigator.barometer(height: instruments.barometer(state)) }
            track.append((Double(tick + 1) * 0.004, navigator.state))
        }
        return track
    }

    @Test func aBodyHeldStillIsFoundWhereItIs() {
        // A body still at (3, −2, 5), turned 30° and level, the navigator starting from nothing: after the first ten seconds its
        // position is within half the satellites' spread on average, its velocity within 0.3 m/s, its tilt within three quarters of
        // a degree — the accelerometer's bias over g, 0.2°, cannot be told from a tilt — and its heading within a degree and a half
        // on average, the gyroscope's bias taken up.
        var truth = Multicopter.State(speeds: [])
        truth.position = [3, -2, 5]
        truth.attitude = simd_quatd(angle: 30 * .pi / 180, axis: [0, 0, 1])
        let track = navigate(truth, seconds: 60).filter { $0.0 > 10 }
        let across = (track.map { pow(simd_length(SIMD2($0.1.position.x - 3, $0.1.position.y + 2)), 2) }.reduce(0, +) / Double(track.count)).squareRoot()
        let speed = track.map { simd_length($0.1.velocity) }.max() ?? 1
        let tilt = track.map { acos(min(simd_dot($0.1.attitude.act(SIMD3(0, 0, 1)), [0, 0, 1]), 1)) }.max() ?? 1
        let heading = (track.map { pow(($0.1.attitude.inverse * truth.attitude).angle, 2) }.reduce(0, +) / Double(track.count)).squareRoot()
        #expect(across < 0.35 && speed < 0.3 && tilt < 0.75 * .pi / 180 && heading < 1.5 * .pi / 180, "\(across) \(speed) \(tilt * 180 / .pi) \(heading * 180 / .pi)")
        #expect(abs((track.last?.1.position.z ?? 0) - 5) < 0.5)
        // Started on the right heading, the gyroscope's bias about the vertical is taken up: the rates it thinks the still body
        // turns at average to nought.
        var aligned = Multicopter.State(speeds: [])
        aligned.attitude = truth.attitude
        let late = navigate(truth, seconds: 60, from: aligned).filter { $0.0 > 30 }.map(\.1.rates.z)
        #expect(abs(late.reduce(0, +) / Double(late.count)) < 3e-4, "\(late.reduce(0, +) / Double(late.count))")
        // Started 30° off, the bias is not wound up by the first large misses: after half a minute it is within half the bias of
        // the gyroscope, where taking it up on any miss leaves twice the bias.
        let unaligned = track.filter { $0.0 > 30 }.map(\.1.rates.z)
        #expect(abs(unaligned.reduce(0, +) / Double(unaligned.count)) < 1e-3, "\(unaligned.reduce(0, +) / Double(unaligned.count))")
        // Thought to face −179° while it faces 179°, it turns the short way to it.
        var facing = truth
        facing.attitude = simd_quatd(angle: 179 * .pi / 180, axis: [0, 0, 1])
        var wrong = facing
        wrong.attitude = simd_quatd(angle: -179 * .pi / 180, axis: [0, 0, 1])
        let found = navigate(facing, seconds: 6, from: wrong).last?.1.attitude ?? wrong.attitude
        let apart = (found.inverse * facing.attitude).angle
        #expect(min(apart, 2 * .pi - apart) < 0.3 * .pi / 180, "\(apart * 180 / .pi)")
    }

    @Test func theGyroscopeIsFollowedInTheFrame() {
        // Turning at (0, 0.3, 0.6) rad/s in its own frame from a roll of 40°, with a gyroscope that does not err: two seconds of
        // steps give the attitude the constant rate gives, q₀ · exp(½ ω t).
        var navigator = Navigator(start: Multicopter.State(attitude: simd_quatd(angle: 40 * .pi / 180, axis: [1, 0, 0]), speeds: []))
        let start = navigator.state.attitude, rate = SIMD3<Double>(0, 0.3, 0.6)
        for _ in 0..<2000 { navigator.predict(rates: rate, force: start.inverse.act([0, 0, 9.80665]), seconds: 0.001) }
        let wanted = start * simd_quatd(angle: simd_length(rate) * 2, axis: simd_normalize(rate))
        #expect(abs((navigator.state.attitude.inverse * wanted).angle) < 1e-4, "\((navigator.state.attitude.inverse * wanted).angle)")
    }

    @Test func aReadingIsTrustedAsItsSpreadSays() {
        // From a spread of 10 m about nought, one fix 10 m away along each axis: across it moves 100 / (100 + 0.7²) of the way, up
        // 100 / (100 + 1.2²), the vertical's fix being the less sure.
        var navigator = Navigator(start: Multicopter.State(speeds: []))
        navigator.satellites(position: [10, 10, 10], velocity: SIMD3())
        #expect(abs(navigator.state.position.x - 1000 / 100.49) < 1e-9 && abs(navigator.state.position.z - 1000 / 101.44) < 1e-9, "\(navigator.state.position)")
    }

    @Test func withoutTheSatellitesItDriftsAndThenFindsItself() {
        // Five seconds without satellites: the accelerometer's bias carries the position off, but by less than 2 m, and five
        // seconds after they come back the position is within 0.6 m again.
        let truth = Multicopter.State(speeds: [])
        let track = navigate(truth, seconds: 40, blind: { $0 > 20 && $0 < 25 })
        let blindEnd = track.first { $0.0 >= 25 }?.1.position ?? SIMD3(), back = track.first { $0.0 >= 30 }?.1.position ?? SIMD3(9, 9, 9)
        #expect(simd_length(SIMD2(blindEnd.x, blindEnd.y)) < 2 && simd_length(SIMD2(blindEnd.x, blindEnd.y)) > 0.05, "\(blindEnd)")
        #expect(simd_length(SIMD2(back.x, back.y)) < 0.6, "\(back)")
    }

    @Test func theQuadcopterFliesByWhatItsNavigatorThinks() throws {
        // The autopilot flying by the navigator's state, the body's truth read by noisy instruments: to 5 m ahead and 2 m up, it
        // ends within a metre of the point, and never leans past the tilt allowed by more than a tenth.
        var (quad, _) = try MulticopterTests.hovering()
        var (pilot, instruments, navigator) = (Autopilot(), Instruments(seed: 3), Navigator(start: quad.state))
        pilot.target = [5, 0, 2]
        var (throttles, tilt, before) = ([Double](), 0.0, quad.state.velocity)
        for step in 0..<15000 {
            if step % 4 == 0 {
                let read = instruments.inertial(quad.state, acceleration: (quad.state.velocity - before) / 0.001)
                navigator.predict(rates: read.rates, force: read.force, seconds: 0.004)
                if step % 100 == 0 {
                    let fix = instruments.satellites(quad.state)
                    navigator.satellites(position: fix.position, velocity: fix.velocity)
                    navigator.compass(heading: instruments.compass(quad.state))
                }
                if step % 20 == 0 { navigator.barometer(height: instruments.barometer(quad.state)) }
                throttles = pilot.throttles(for: quad, seen: navigator.state, seconds: 0.004)
            }
            before = quad.state.velocity
            quad.step(0.001, throttles: throttles)
            tilt = max(tilt, acos(min(quad.state.attitude.act(SIMD3(0, 0, 1)).z, 1)))
        }
        #expect(simd_length(quad.state.position - [5, 0, 2]) < 1 && tilt < 0.66, "\(quad.state.position) \(tilt)")
    }
}

extension Instruments {
    /// The first inertial reading of a fresh set, for comparing seeds.
    func inertialFirst(_ state: Multicopter.State) -> SIMD3<Double> {
        var copy = self
        return copy.inertial(state, acceleration: SIMD3()).rates
    }
}

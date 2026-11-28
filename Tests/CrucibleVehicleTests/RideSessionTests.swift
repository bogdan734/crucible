import CrucibleWorld
import Foundation
import Testing
import simd

@testable import CrucibleVehicle

/// A drive round a track: on the line at the start, its laps timed, its wheels on grass off the road, and fast enough for 120
/// frames a second.
@Suite struct RideSessionTests {
    /// The stick a driver holds to keep to the centreline at `speed` by pure pursuit from the rear axle.
    private func driver(_ session: RideSession, speed wanted: Double) -> RideInput.Stick {
        let car = session.car, forward = car.state.attitude.act(SIMD3(1, 0, 0)), heading = atan2(forward.y, forward.x)
        let rear = SIMD2(car.state.position.x, car.state.position.y) - car.spec.frontShare * car.spec.wheelbase * SIMD2(cos(heading), sin(heading))
        let target = session.track.point(along: session.track.nearest(to: rear).along + max(6, 0.6 * car.speed)).position, line = target - rear
        let bearing = remainder(atan2(line.y, line.x) - heading, 2 * .pi), steer = atan(2 * car.spec.wheelbase * sin(bearing) / simd_length(line))
        let allowed = min(25 * .pi / 180, atan(car.spec.wheelbase * 10 / (car.speed * car.speed))), miss = wanted - car.speed
        return RideInput.Stick(throttle: min(max(0.3 * miss, 0), 1), brake: min(max(-0.3 * miss, 0), 1), steer: min(max(steer / allowed, -1), 1))
    }

    @Test func itStartsOnTheLineFacingAlongTheTrack() {
        let track = RideTrack(seed: 5), session = RideSession(spec: .bmw335iE92, track: track), start = track.point(along: 0)
        let forward = session.car.state.attitude.act(SIMD3(1, 0, 0))
        #expect(simd_length(SIMD2(session.car.state.position.x, session.car.state.position.y) - start.position) < 1e-9)
        #expect(abs(remainder(atan2(forward.y, forward.x) - start.heading, 2 * .pi)) < 1e-9 && session.laps.isEmpty && session.car.speed == 0)
    }

    @Test func aLapDrivenRoundIsTimed() {
        // Driven round twice at 15 m/s by a driver on the stick, each lap takes about the track's length over that speed, the first
        // with the start's pull away, the second a little less; the best is the faster; the drive is kept, a hundredth at a time;
        // it stays on the road.
        let track = RideTrack(seed: 5)
        var (session, offRoad) = (RideSession(spec: .bmw335iE92, track: track), false)
        for _ in 0..<24000 where session.laps.count < 2 {
            session.advance(1.0 / 120, keys: [], stick: driver(session, speed: 15))
            offRoad = offRoad || session.car.surfaces.contains(.grass)
        }
        let (first, second) = (session.laps.first ?? 0, session.laps.last ?? 0), expected = track.length / 15
        #expect(session.laps.count == 2 && first > expected && first < 1.1 * expected && second < first && abs(second / expected - 1) < 0.05, "\(session.laps) \(expected)")
        #expect(session.best == second && !offRoad)
        #expect(abs(Double(session.recording.samples.count) - session.car.state.time * 100) < 1.5 && abs(session.lapTime) < 0.02)
    }

    @Test func offTheRoadItsWheelsAreOnGrass() {
        // Moved 5 m to the left of a road 10 m wide, its left wheels, 0.75 m further out, are on the grass and its right ones, as far
        // in, on the asphalt; 20 m off, all four on the grass.
        let track = RideTrack(seed: 5)
        var session = RideSession(spec: .bmw335iE92, track: track)
        let start = track.point(along: 0), left = SIMD2(-sin(start.heading), cos(start.heading))
        session.place(at: start.position + 5 * left, heading: start.heading)
        session.advance(0.01, keys: [], stick: nil)
        #expect(session.car.surfaces == [.grass, .asphalt, .grass, .asphalt], "\(session.car.surfaces)")
        session.place(at: start.position + 20 * left, heading: start.heading)
        session.advance(0.01, keys: [], stick: nil)
        #expect(session.car.surfaces == [WorldSurface](repeating: .grass, count: 4))
    }

    @Test func aFrameOfDrivingTakesFarLessThanAHundredAndTwentiethOfASecond() {
        // Ten seconds of frames at 120 a second, full throttle on the keys: the middle of the frames' driving times is under a tenth
        // of the 8.3 ms a frame has, which leaves the rest to drawing — the middle, as a busy machine stretches a few frames; and a
        // frame stalled for a second drives no more than a tenth of one.
        var session = RideSession(spec: .bmw335iE92, track: RideTrack(seed: 5))
        let clock = ContinuousClock()
        let times = (0..<1200).map { _ in clock.measure { session.advance(1.0 / 120, keys: [.throttle], stick: nil) } }.sorted()
        #expect(times[600] < .microseconds(830), "\(times[600])")
        let before = session.car.state.time
        session.advance(1, keys: [], stick: nil)
        #expect(abs(session.car.state.time - before - 0.1) < 0.011)
    }
}

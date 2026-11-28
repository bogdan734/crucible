import Foundation
import simd

/// What a drone makes of its instruments: a Kalman filter on the errors of an inertial navigator, aided by the satellites, as small
/// autopilots' estimators are at heart (Groves, "Principles of GNSS, Inertial, and Multisensor Integrated Navigation Systems",
/// ch. 14). The attitude is carried on by the gyroscope's rates and the position and velocity by the specific force turned into the
/// world, gravity taken out. Along each axis the filter keeps the position, the velocity and a third error: across, the tilt — a
/// tilt of θ turns g θ of gravity into a false acceleration across, which the satellites' velocities give away, so the tilt is found
/// even in a hover, and it is taken off the attitude after each correction; up, the accelerometer's bias, which the barometer and
/// the satellites' heights give away. The heading is turned towards the compass, an integral taking up the
/// gyroscope's bias about the vertical while the heading's miss is small — a large miss is the heading still being found, not a
/// bias; the barometer corrects the height.
public struct Navigator: Sendable {
    /// rad/s of turn per rad of the compass's miss, and the integral's 1/s.
    public var heading = 0.5
    public var integral = 0.05
    /// The satellites' and the barometer's spreads, as the instruments have them.
    public var spreads = Instruments.Spreads()
    /// m/s² the predicted acceleration may be off by; rad/s the tilt may wander by, and m/s² a second the accelerometer's bias.
    public var unmodelled = 0.1
    public var wander = SIMD3<Double>(0.003, 0.003, 0.001)
    /// What the drone is thought to be doing.
    public private(set) var state: Multicopter.State
    /// Along each axis, the covariance of position, velocity and tilt error.
    public private(set) var covariance = [simd_double3x3](repeating: simd_double3x3(diagonal: SIMD3(100, 10, 0.01)), count: 3)
    /// The accelerometer's bias the filter has found along the vertical, m/s².
    public var accelerometerBias: Double { tilt.z }
    /// Along x and y, the tilt error found and not yet taken off the attitude; along z, the accelerometer's bias.
    private var tilt = SIMD3<Double>()
    private var bias = SIMD3<Double>()
    /// The compass's last word: the heading's miss about the world's up, in the frame, held till the next.
    private var turn = SIMD3<Double>()

    /// How much each axis's third error puts into its acceleration: g of a tilt about y into x, about x into −y; all of the
    /// accelerometer's bias into the vertical.
    static let coupling = SIMD3<Double>(Multicopter.gravity, -Multicopter.gravity, 1)

    public init(start: Multicopter.State) { state = start }

    /// Steps the estimate `seconds` on with the inertial unit's `rates` and `force`.
    public mutating func predict(rates: SIMD3<Double>, force: SIMD3<Double>, seconds: Double) {
        let error = heading * turn
        if simd_length(turn) < 0.1 { bias += integral * error * seconds }
        state.rates = rates + bias
        let corrected = state.rates + error, spin = simd_quatd(ix: corrected.x, iy: corrected.y, iz: corrected.z, r: 0)
        state.attitude = simd_normalize(simd_quatd(vector: state.attitude.vector + 0.5 * seconds * (state.attitude * spin).vector))
        let acceleration = state.attitude.act(force) - SIMD3(0, 0, Multicopter.gravity)
        for axis in 0..<3 {
            let leak = Self.coupling[axis]
            let step = simd_double3x3(rows: [SIMD3(1, seconds, -leak * seconds * seconds / 2), SIMD3(0, 1, -leak * seconds), SIMD3(0, 0, 1)])
            let moved = step * SIMD3(state.position[axis], state.velocity[axis], tilt[axis]) + SIMD3(seconds * seconds / 2, seconds, 0) * acceleration[axis]
            (state.position[axis], state.velocity[axis], tilt[axis]) = (moved.x, moved.y, moved.z)
            let a = unmodelled * unmodelled, w = wander[axis] * wander[axis] * seconds
            let noise = simd_double3x3(rows: [
                SIMD3(pow(seconds, 4) / 4 * a, pow(seconds, 3) / 2 * a, 0), SIMD3(pow(seconds, 3) / 2 * a, seconds * seconds * a, 0), SIMD3(0, 0, w),
            ])
            covariance[axis] = step * covariance[axis] * step.transpose + noise
        }
        state.time += seconds
    }

    /// Corrects with the satellites' `position` and `velocity`, and takes the tilt found off the attitude.
    public mutating func satellites(position: SIMD3<Double>, velocity: SIMD3<Double>) {
        for axis in 0..<3 {
            let spread = axis < 2 ? spreads.across : spreads.up
            correct(axis, measured: 0, position[axis], spread: spread)
            correct(axis, measured: 1, velocity[axis], spread: spreads.speed)
        }
        // The tilt along x is about y, along y about −x: turned back in the world.
        let back = simd_quatd(angle: simd_length(SIMD2(tilt.x, tilt.y)), axis: simd_length(SIMD2(tilt.x, tilt.y)) > 0 ? simd_normalize(SIMD3(tilt.y, tilt.x, 0)) : SIMD3(0, 0, 1))
        state.attitude = simd_normalize(back.inverse * state.attitude)
        (tilt.x, tilt.y) = (0, 0)
    }

    /// Corrects with the barometer's `height`.
    public mutating func barometer(height: Double) { correct(2, measured: 0, height, spread: spreads.barometer) }

    /// Turns the attitude towards the compass's `heading` from now until the compass is read again.
    public mutating func compass(heading measured: Double) {
        let facing = state.attitude.act(SIMD3(1, 0, 0)), miss = remainder(measured - atan2(facing.y, facing.x), 2 * .pi)
        turn = miss * state.attitude.inverse.act(SIMD3(0, 0, 1))
    }

    /// One reading of the `measured` part — 0 the position, 1 the velocity — of `axis`, the filter's state corrected towards it.
    private mutating func correct(_ axis: Int, measured part: Int, _ value: Double, spread: Double) {
        let p = covariance[axis], column = p[part], gain = column / (column[part] + spread * spread)
        let now = SIMD3(state.position[axis], state.velocity[axis], tilt[axis]), next = now + gain * (value - now[part])
        (state.position[axis], state.velocity[axis], tilt[axis]) = (next.x, next.y, next.z)
        covariance[axis] = p - simd_double3x3(columns: (gain * column.x, gain * column.y, gain * column.z))
    }
}

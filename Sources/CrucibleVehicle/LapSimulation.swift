import CrucibleWorld
import Foundation

/// A car round a track as a point mass that holds, at each stretch, the fastest speed its tyres, engine and brakes allow (the
/// quasi-steady-state model of lap-time simulation): the bends cap its speed by the grip (v² · bend ≤ grip · g), braking works back
/// from every cap and the engine's force, within the driven axle's grip, forward from the stretch before. Grip is shared between the
/// bend and the push (a friction circle). Not modelled: weight shifted by cornering, lift, bumps, the pause of a gear change, the spin
/// of wheels and engine, a driver's margin.
public struct LapSimulation: Sendable {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public struct Lap: Sendable, Equatable {
        /// s.
        public let time: Double
        /// m/s at the start of each stretch and, last, at the end of the track (on a closed track the first again).
        public let speeds: [Double]
        /// m.
        public let distance: Double

        public var averageSpeed: Double { distance / time }
    }

    private static let gravity = 9.80665

    private let spec: VehicleSpec
    private let grip: Double
    private let brakingGrip: Double
    private let rolling: Double
    private let atmosphere: WorldAtmosphere
    private let efficiency: Double

    /// The car on `surface` in `atmosphere`, `efficiency` of its engine's torque reaching the wheels; `braking` the g the tyres hold when
    /// it stops in a straight line on asphalt (what its stopping distance says), where the bends alone use the tyres' own grip.
    public init(
        _ spec: VehicleSpec, on surface: WorldSurface = .asphalt, atmosphere: WorldAtmosphere = .standard, efficiency: Double = 0.9, braking: Double? = nil
    ) {
        self.spec = spec
        self.atmosphere = atmosphere
        self.efficiency = efficiency
        grip = ChronoVehicle.grip(spec, on: surface)
        var stopping = spec
        stopping.tire.friction = braking ?? spec.tire.friction
        brakingGrip = ChronoVehicle.grip(stopping, on: surface)
        rolling = ChronoVehicle.rolling(spec, on: surface).tire.rollingResistance
    }

    /// The lap's speeds and time. A closed track is run as a flying lap from its slowest point; an open one from a standstill to its
    /// end at the speed its last stretch's bend allows.
    public func run(_ track: LapTrack) throws(Failure) -> Lap {
        let count = track.lengths.count
        let stretches = (0..<count).map { stretch(of: track, $0) }
        let bends = stretches.map(bendSpeed)
        func cap(_ boundary: Int) -> Double {
            let before = boundary > 0 ? bends[boundary - 1] : (track.isClosed ? bends[count - 1] : .infinity)
            let after = boundary < count ? bends[boundary] : (track.isClosed ? bends[0] : .infinity)
            return min(before, after)
        }
        var start = 0
        if track.isClosed {
            start = (0..<count).min { cap($0) < cap($1) } ?? 0
            guard cap(start).isFinite else { throw Failure("a closed track with no bend has no slowest point to start the lap from") }
        }
        let order = (0..<count).map { stretches[(start + $0) % count] }
        var braking = (0...count).map { cap((start + $0) % count) }
        for index in stride(from: count - 1, through: 0, by: -1) {
            braking[index] = min(braking[index], precede(braking[index + 1], over: order[index]))
        }
        var speeds = [track.isClosed ? braking[0] : 0]
        for index in 0..<count {
            speeds.append(min(braking[index + 1], try advance(speeds[index], over: order[index], at: (start + index) % count)))
        }
        var time = 0.0
        for index in 0..<count { time += 2 * order[index].length / (speeds[index] + speeds[index + 1]) }
        var inTrackOrder = [Double](repeating: 0, count: count + 1)
        for index in 0..<count { inTrackOrder[(start + index) % count] = speeds[index] }
        inTrackOrder[count] = track.isClosed ? inTrackOrder[0] : speeds[count]
        return Lap(time: time, speeds: inTrackOrder, distance: track.lengths.reduce(0, +))
    }

    /// What a stretch of the track puts on the car.
    struct Stretch {
        var length: Double
        var curvature: Double
        /// Of the slope's angle.
        var sine: Double
        var cosine: Double
        var density: Double
    }

    /// The share of the grip that is left for pushing or braking at `speed` once the bend, with v² · curvature / (g cos θ) of it, has
    /// taken its part: what the friction circle leaves.
    static func longitudinalGrip(friction: Double, speed: Double, curvature: Double, cosine: Double) -> Double {
        let sideways = speed * speed * curvature / (gravity * cosine)
        return max(friction * friction - sideways * sideways, 0).squareRoot()
    }

    private func stretch(of track: LapTrack, _ index: Int) -> Stretch {
        let cosine = 1 / (1 + track.gradients[index] * track.gradients[index]).squareRoot()
        return Stretch(
            length: track.lengths[index], curvature: track.curvatures[index], sine: track.gradients[index] * cosine, cosine: cosine,
            density: atmosphere.at(track.altitudes[index]).density)
    }

    private func bendSpeed(_ stretch: Stretch) -> Double {
        stretch.curvature > 0 ? (grip * Self.gravity * stretch.cosine / stretch.curvature).squareRoot() : .infinity
    }

    /// N against the car's motion: the air, the tyres' rolling and the slope.
    private func resistance(at speed: Double, on stretch: Stretch) -> Double {
        0.5 * stretch.density * spec.dragCoefficient * spec.frontalArea * speed * speed
            + spec.mass * Self.gravity * (rolling * stretch.cosine + stretch.sine)
    }

    /// N at the wheels from the gear that pulls hardest at `speed`, none above the revs the engine bears in any gear.
    private func drive(at speed: Double) -> Double {
        var best = 0.0
        for gear in spec.gears {
            let ratio = gear * spec.finalDrive, revs = speed / spec.tire.radius * ratio * 30 / .pi
            if revs <= spec.maxRPM { best = max(best, torque(at: revs) * ratio * efficiency / spec.tire.radius) }
        }
        return best
    }

    /// N·m at `revs` rpm: the table's ends held beyond it.
    private func torque(at revs: Double) -> Double {
        guard let first = spec.torque.first, let last = spec.torque.last else { return 0 }
        if revs <= first[0] { return first[1] }
        if revs >= last[0] { return last[1] }
        let above = spec.torque.firstIndex { $0[0] >= revs } ?? spec.torque.count - 1
        let (low, high) = (spec.torque[above - 1], spec.torque[above])
        return low[1] + (high[1] - low[1]) * (revs - low[0]) / (high[0] - low[0])
    }

    /// m/s² along the track at `speed`, negative where the car slows: the engine's pull or what the driven axle's tyres can hold,
    /// whichever is less, with the push's own shift of weight on to or off the axle, less the resistance.
    private func acceleration(at speed: Double, on stretch: Stretch) -> Double {
        let (against, weight) = (resistance(at: speed, on: stretch), spec.mass * Self.gravity * stretch.cosine)
        let friction = Self.longitudinalGrip(friction: grip, speed: speed, curvature: stretch.curvature, cosine: stretch.cosine)
        let shift = spec.centreHeight / spec.wheelbase
        let hold = spec.drive == .rear
            ? friction * (weight * (1 - spec.frontShare) - against * shift) / (1 - friction * shift)
            : friction * (weight * spec.frontShare + against * shift) / (1 + friction * shift)
        return (min(drive(at: speed), max(hold, 0)) - against) / spec.mass
    }

    /// m/s² the brakes take off the speed: all four tyres holding what share of their braking grip the bend leaves them, within what
    /// the brakes themselves bear, the resistance helping.
    private func deceleration(at speed: Double, on stretch: Stretch) -> Double {
        let left = Self.longitudinalGrip(friction: grip, speed: speed, curvature: stretch.curvature, cosine: stretch.cosine) / grip
        let tyres = left * brakingGrip * spec.mass * Self.gravity * stretch.cosine, brakes = 2 * (spec.frontBrake + spec.rearBrake) / spec.tire.radius
        return max(min(tyres, brakes) + resistance(at: speed, on: stretch), 0) / spec.mass
    }

    /// The speed at the end of `stretch` for one `speed` at its start under full power; the pull is read at the speed it starts from and
    /// again at the mean of that and the first answer.
    private func advance(_ speed: Double, over stretch: Stretch, at index: Int) throws(Failure) -> Double {
        var end = speed
        for _ in 0..<2 {
            let squared = speed * speed + 2 * acceleration(at: (speed + end) / 2, on: stretch) * stretch.length
            guard squared > 0 else { throw Failure("the car stalls on stretch \(index): its engine and tyres cannot climb it") }
            end = squared.squareRoot()
        }
        return end
    }

    /// The speed at the start of `stretch` that braking at full strength slows to `speed` at its end, read like `advance`.
    private func precede(_ speed: Double, over stretch: Stretch) -> Double {
        guard speed.isFinite else { return speed }
        var start = speed
        for _ in 0..<2 {
            start = (speed * speed + 2 * deceleration(at: (speed + start) / 2, on: stretch) * stretch.length).squareRoot()
        }
        return start
    }
}

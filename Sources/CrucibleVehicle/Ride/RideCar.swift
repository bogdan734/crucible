import CrucibleWorld
import Foundation
import simd

/// A car of fourteen degrees of freedom on level ground, to drive in real time: the body's six, each wheel's spin, and each
/// wheel's height against its spring. The body is a rigid box of the car's sprung mass whose corners hold the wheels on springs
/// and dampers along the vertical; a wheel is a point mass on its tyre's radial spring, spinning under the drive, its brake and its
/// tyre's pull, and carried along by the body. A tyre pulls by `RideTire` — the Magic Formula of the sedan tyre in Chrono's
/// data, its friction across at its nominal load scaled to the spec's — and pulls at the ground, so the body rolls and pitches
/// about it. The masses and springs are those the Chrono bridge sets (`ChronoVehicleFiles`): the body rides at 1.3 Hz in front and
/// 1.5 behind at a third of critical damping, so that the bridge is a ruler with the same inputs. The engine follows the spec's
/// curve through an automatic box and an open differential, slipping its clutch below 1000 rpm; a traction control and an
/// anti-lock hold the driven and the braked wheels' slip at their tyres' peak. A wheel's spin is stepped implicitly against its
/// own tyre, which at low speed is far stiffer than the step; the rest semi-implicitly, a step of 1 ms.
public struct RideCar: Sendable {
    public struct Controls: Sendable, Equatable {
        /// Nought to one.
        public var throttle: Double
        public var brake: Double
        /// The front wheels' angle, rad, positive to the left; held within 25°.
        public var steer: Double

        public init(throttle: Double = 0, brake: Double = 0, steer: Double = 0) { (self.throttle, self.brake, self.steer) = (throttle, brake, steer) }
    }

    public struct State: Sendable, Equatable {
        /// The body's centre of mass and its velocity in the world: x and y along the ground, z up.
        public var position = SIMD3<Double>()
        public var velocity = SIMD3<Double>()
        /// Body to world — the body's x forward, y left, z up — and the body's rates in the body, rad/s.
        public var attitude = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        public var rates = SIMD3<Double>()
        /// Front left, front right, rear left, rear right: each wheel's spin, rad/s, its centre's height above the ground, m, and how
        /// fast it climbs, m/s.
        public var spins = [Double](repeating: 0, count: 4)
        public var heights = [Double](repeating: 0, count: 4)
        public var climbs = [Double](repeating: 0, count: 4)
        public var gear = 1
        public var time = 0.0

        public init() {}
    }

    public static let gravity = 9.80665
    public let spec: VehicleSpec
    public var state = State()
    public var tractionControl = true
    public var antiLock = true
    public var tire: RideTire
    /// What each wheel stands on: its tyre grips and rolls as that surface does against asphalt (`WorldSurface`).
    public var surfaces = [WorldSurface](repeating: .asphalt, count: 4)
    /// N each tyre pressed on the ground with at the last step.
    public private(set) var tireLoads: [Double]

    /// The body's mass, the box's moments of inertia (the bridge's, the wheels' masses added about the vertical), and the wheel
    /// centres at rest from the body's centre of mass.
    private let sprungMass: Double, inertia: SIMD3<Double>, corners: [SIMD3<Double>]
    /// Each corner's spring and damper at the wheel, and the force its spring holds at rest.
    private let springRates: [Double], dampings: [Double], restForces: [Double]

    /// The bridge's wheel, tyre and suspension parts at a corner, kg; a wheel's, tyre's and half shaft's inertia about its axle.
    static let unsprung = 13.2 + 11.5 + 5.143, spinInertia = 0.42 + 0.679 + 0.4
    /// A tyre's radial stiffness, the engine's inertia and the driveline's efficiency: not checked. The tyre is not damped: the
    /// dampers hold its wheel's hop at a third of critical as well.
    static let tireStiffness = 250_000.0, engineInertia = 0.2, efficiency = 0.9

    public init(spec: VehicleSpec) {
        self.spec = spec
        // The stand-in tyre grips across at its nominal load as the spec's tyre does.
        tire = RideTire(scale: spec.tire.friction / 1.0489)
        let g = Self.gravity, sprung = spec.mass - 4 * Self.unsprung
        // The body's share on the front springs, so that the front tyres carry the spec's share of the whole car.
        let front = (spec.frontShare * spec.mass - 2 * Self.unsprung) / sprung, (ahead, behind) = ((1 - front) * spec.wheelbase, front * spec.wheelbase)
        let masses = [front, front, 1 - front, 1 - front].map { sprung * $0 / 2 }
        let frequencies = [1.3, 1.3, 1.5, 1.5]
        springRates = zip(masses, frequencies).map { $0 * pow(2 * .pi * $1, 2) }
        dampings = zip(springRates, masses).map { 2 * 0.3 * ($0 * $1).squareRoot() }
        restForces = masses.map { $0 * g }
        let wheelHeights = masses.map { spec.tire.radius - ($0 + Self.unsprung) * g / Self.tireStiffness }
        let centre = (spec.mass * spec.centreHeight - Self.unsprung * wheelHeights.reduce(0, +)) / sprung
        let (xs, ys) = ([ahead, ahead, -behind, -behind], [spec.frontTrack / 2, -spec.frontTrack / 2, spec.rearTrack / 2, -spec.rearTrack / 2])
        corners = (0..<4).map { SIMD3(xs[$0], ys[$0], wheelHeights[$0] - centre) }
        let (length, width, height) = (spec.wheelbase + 1.6, max(spec.frontTrack, spec.rearTrack) + 0.2, 1.4)
        let box = 0.8 * sprung / 12 * SIMD3(width * width + height * height, length * length + height * height, length * length + width * width)
        inertia = box + SIMD3(0, 0, corners.map { Self.unsprung * ($0.x * $0.x + $0.y * $0.y) }.reduce(0, +))
        sprungMass = sprung
        state.position.z = centre
        state.heights = wheelHeights
        tireLoads = masses.map { ($0 + Self.unsprung) * g }
    }

    /// m/s along the ground.
    public var speed: Double { simd_length(SIMD2(state.velocity.x, state.velocity.y)) }

    /// The engine's speed, rpm, as the driven wheels turn it in the gear engaged; idling at 1000 below that.
    public var engineRPM: Double { max(drivenSpin * ratio * 30 / .pi, 1000) }

    /// Hz the body heaves at on its springs and its tyres in series.
    public var heaveFrequency: Double {
        springRates.map { $0 * Self.tireStiffness / ($0 + Self.tireStiffness) }.reduce(0, +).squareRoot() / sprungMass.squareRoot() / (2 * .pi)
    }

    /// m from wheel `index`'s centre to the ground: the radius it rolls on.
    public func rollingRadius(_ index: Int) -> Double { state.heights[index] }

    /// Advances `seconds` under `controls`.
    public mutating func step(_ seconds: Double, controls given: Controls) {
        let s = state, g = Self.gravity, turn = s.attitude
        let steer = min(max(given.steer, -25 * .pi / 180), 25 * .pi / 180), brake = min(max(given.brake, 0), 1)
        let omega = turn.act(s.rates), driven = spec.drive == .rear ? [2, 3] : [0, 1]
        let rpm = drivenSpin * ratio * 30 / .pi, engaged = rpm >= 1000
        var throttle = min(max(given.throttle, 0), 1)
        // Each wheel's ground speed along and across its heading, and its longitudinal slip as the wheel now turns.
        let frames = (0..<4).map { index -> (along: SIMD3<Double>, across: SIMD3<Double>, arm: SIMD3<Double>, vx: Double, vy: Double) in
            let angle = index < 2 ? steer : 0, heading = turn.act(SIMD3(cos(angle), sin(angle), 0))
            let along = simd_normalize(SIMD3(heading.x, heading.y, 0)), across = SIMD3(-along.y, along.x, 0)
            let corner = turn.act(corners[index]), arm = SIMD3(corner.x, corner.y, -s.position.z)
            let ground = s.velocity + simd_cross(omega, arm)
            return (along, across, arm, simd_dot(ground, along), simd_dot(ground, across))
        }
        func slip(_ index: Int, _ spin: Double) -> Double { (spin * s.heights[index] - frames[index].vx) / max(abs(frames[index].vx), 1) }
        if tractionControl {
            let spinning = driven.map { slip($0, s.spins[$0]) }.reduce(0, +) / 2, peak = tire.peakSlip(load: driven.map { tireLoads[$0] }.reduce(0, +) / 2)
            if spinning > peak { throttle *= max(0.1, 1 - 10 * (spinning - peak)) }
        }
        let torque = throttle * engineTorque(rpm)
        var (force, moment) = (SIMD3<Double>(0, 0, -sprungMass * g), SIMD3<Double>())
        var horizontal = SIMD3<Double>()
        var (spins, heights, climbs, loads) = (s.spins, s.heights, s.climbs, [Double](repeating: 0, count: 4))
        for index in 0..<4 {
            let frame = frames[index], corner = turn.act(corners[index]), point = s.position + corner
            let climb = s.velocity.z + simd_cross(omega, corner).z
            let spring = restForces[index] + springRates[index] * (s.heights[index] - point.z) + dampings[index] * (s.climbs[index] - climb)
            let squash = spec.tire.radius - s.heights[index]
            let load = squash > 0 ? Self.tireStiffness * squash : 0
            loads[index] = load
            /// The tyre's pull along and across its heading with the wheel at `spin`.
            let surface = surfaces[index], traction = surface.friction / WorldSurface.asphalt.friction
            func pull(_ spin: Double) -> SIMD2<Double> { traction * tire.pull(load: load, slip: slip(index, spin), angle: atan(-frame.vy / max(abs(frame.vx), 1))) }
            let radius = s.heights[index], wheelInertia = Self.spinInertia + (driven.contains(index) && engaged ? Self.engineInertia * ratio * ratio / 2 : 0)
            let drive = driven.contains(index) ? torque * ratio * Self.efficiency / 2 : 0
            var braking = brake * (index < 2 ? spec.frontBrake : spec.rearBrake)
            let peak = tire.peakSlip(load: load), slipping = slip(index, s.spins[index])
            if antiLock, slipping < -peak { braking *= max(0, 1 + 10 * (slipping + peak)) }
            // The spin's implicit step against the tyre's pull; the brake and the rolling resistance then take it towards nought,
            // never past it.
            let now = pull(s.spins[index]), slope = (pull(s.spins[index] + 1e-3).x - now.x) / 1e-3, give = wheelInertia + seconds * radius * max(slope, 0)
            let free = s.spins[index] + seconds * (drive - radius * now.x) / give
            let rolling = spec.tire.rollingResistance * surface.rollingResistance / WorldSurface.asphalt.rollingResistance
            let held = seconds * (braking + rolling * load * radius) / give
            spins[index] = abs(free) <= held ? 0 : free - held * (free > 0 ? 1 : -1)
            let pulled = pull(spins[index]), grip = pulled.x * frame.along + pulled.y * frame.across
            horizontal += grip
            force.z += spring
            moment += simd_cross(frame.arm, grip) + simd_cross(corner, SIMD3(0, 0, spring))
            climbs[index] = s.climbs[index] + seconds * (load - spring - Self.unsprung * g) / Self.unsprung
            heights[index] = s.heights[index] + seconds * climbs[index]
        }
        let flat = SIMD3(s.velocity.x, s.velocity.y, 0)
        horizontal -= 0.5 * 1.225 * spec.dragCoefficient * spec.frontalArea * simd_length(flat) * flat
        var next = s
        // The wheels go along with the body: the whole car's mass takes the horizontal forces, the body's alone the vertical.
        next.velocity = s.velocity + seconds * SIMD3(horizontal.x / spec.mass, horizontal.y / spec.mass, force.z / sprungMass)
        next.position = s.position + seconds * next.velocity
        let inside = turn.inverse.act(moment)
        next.rates = s.rates + seconds * (inside - simd_cross(s.rates, inertia * s.rates)) / inertia
        let spin = simd_quatd(ix: next.rates.x, iy: next.rates.y, iz: next.rates.z, r: 0)
        next.attitude = simd_normalize(simd_quatd(vector: s.attitude.vector + 0.5 * seconds * (s.attitude * spin).vector))
        (next.spins, next.heights, next.climbs, next.time) = (spins, heights, climbs, s.time + seconds)
        state = next
        tireLoads = loads
        let turning = drivenSpin * ratio * 30 / .pi
        if turning > spec.shiftUp, state.gear < spec.gears.count { state.gear += 1 } else if turning < spec.shiftDown, state.gear > 1 { state.gear -= 1 }
    }

    private var ratio: Double { spec.gears[state.gear - 1] * spec.finalDrive }

    private var drivenSpin: Double { spec.drive == .rear ? (state.spins[2] + state.spins[3]) / 2 : (state.spins[0] + state.spins[1]) / 2 }

    /// N·m at full throttle at `rpm`, straight between the spec's points and flat beyond them.
    private func engineTorque(_ rpm: Double) -> Double {
        let points = spec.torque
        guard let after = points.firstIndex(where: { $0[0] >= rpm }) else { return points.last?[1] ?? 0 }
        guard after > 0 else { return points[0][1] }
        let (low, high) = (points[after - 1], points[after]), share = (rpm - low[0]) / (high[0] - low[0])
        return low[1] + share * (high[1] - low[1])
    }
}

import Foundation
import simd
import CrucibleWorld

/// A rocket's flight with six degrees of freedom round the Earth the launch names, a still sphere or the turning WGS 84 ellipsoid, flown
/// in axes that do not turn: its centre moves under thrust along its axis, drag against the air it moves through (which turns with the
/// Earth), Barrowman's normal force at the centre of pressure and gravity; it turns under the moment of that normal force about its centre
/// of mass, the pitch damping of its parts and of its exhaust (jet damping), with no roll. Its mass, centre and inertia follow the
/// propellant burnt. It is held on its rail until it is clear of it, stages drop after their burnout and the next lights, and a parachute
/// brings the last down as a point. Runge–Kutta of fourth order with steps cut at every burnout, separation and opening.
public enum RocketFlight {
    public struct Event: Equatable, Sendable {
        public var name: String
        public var time: Double
        public var altitude: Double
        public var speed: Double
    }

    /// The flight at a moment: s, m above sea level, m east, north and up of the pad in its plane, m/s, Mach, kg, N, rad, Pa.
    public struct Sample: Equatable, Sendable {
        public var time: Double
        public var altitude: Double
        public var position: SIMD3<Double>
        public var speed: Double
        public var mach: Double
        public var mass: Double
        public var thrust: Double
        public var angleOfAttack: Double
        public var dynamicPressure: Double
    }

    /// What the flight came to: its samples every 0.05 s and its events; the highest it rose above the pad, m, when and where; the last
    /// burnout, and where and how fast it was then in the flight's axes; the speed leaving the rail; the most speed, Mach and dynamic
    /// pressure; the second it landed, or the end of the time run. Speeds in samples and events are over the ground.
    public struct Result: Equatable, Sendable {
        public var samples: [Sample]
        public var events: [Event]
        public var apogee: Double
        public var apogeeTime: Double
        public var apogeePosition: SIMD3<Double>
        public var burnout: Event
        /// m and m/s at the last burnout in the flight's axes that do not turn: for the orbit it reached.
        public var burnoutPosition: SIMD3<Double>
        public var burnoutVelocity: SIMD3<Double>
        public var railExitSpeed: Double
        public var maxSpeed: Double
        public var maxMach: Double
        public var maxDynamicPressure: Double
        public var landing: Double
        public var budget: Budget
    }

    /// m/s of the powered flight: the thrust's ideal Δv, ∫T/m dt, and what gravity, the air and steering (thrust off the velocity) took
    /// of it; what is left is the speed gained.
    public struct Budget: Equatable, Sendable {
        public var ideal: Double
        public var gravity: Double
        public var aerodynamic: Double
        public var steering: Double
    }

    /// The moving state: position and velocity round the Earth's centre, m and m/s; attitude, the quaternion from the body (x along
    /// the axis to the nose) to those axes; the body's rate of turn, rad/s.
    struct State {
        var position: SIMD3<Double>
        var velocity: SIMD3<Double>
        var attitude: SIMD4<Double>
        var rate: SIMD3<Double>

        static func + (a: State, b: State) -> State {
            State(position: a.position + b.position, velocity: a.velocity + b.velocity, attitude: a.attitude + b.attitude, rate: a.rate + b.rate)
        }

        static func * (a: State, k: Double) -> State {
            State(position: a.position * k, velocity: a.velocity * k, attitude: a.attitude * k, rate: a.rate * k)
        }
    }

    /// A stack's aerodynamics worked out once: its parts' slopes and centres, its centre of pressure, its drag model.
    private struct Aerodynamics {
        let parts: [RocketAirframe.Component]
        let slope: Double
        let centre: Double
        let drag: RocketAirframe.Drag
        let area: Double

        init(_ airframe: RocketAirframe) {
            (parts, slope, centre) = (airframe.components, airframe.normalForceSlope, airframe.centreOfPressure)
            (drag, area) = (airframe.dragModel(), airframe.referenceArea)
        }
    }

    /// Barrowman's normal force on a body whose axis is `axis` moving through the air at `relative` m/s: `dynamic` Pa on `area` m² at
    /// `slope` per radian times the sine of the angle of attack, across the axis against the body's sideways motion; and that angle.
    static func normalForce(relative: SIMD3<Double>, axis: SIMD3<Double>, dynamic: Double, area: Double, slope: Double) -> (force: SIMD3<Double>, attack: Double) {
        let speed = simd_length(relative)
        guard speed > 0 else { return (.zero, 0) }
        let lateral = relative - simd_dot(relative, axis) * axis, across = simd_length(lateral)
        let attack = atan2(across, simd_dot(relative, axis))
        guard across > 0 else { return (.zero, attack) }
        return (-dynamic * area * slope * (across / speed) * lateral / across, attack)
    }

    /// The gusts' axes at a place: along where the wind blows to (east in still air), across to the left of that, and up.
    static func gustAxes(windFrom: Double?, up: SIMD3<Double>, east: SIMD3<Double>, north: SIMD3<Double>) -> (along: SIMD3<Double>, across: SIMD3<Double>, up: SIMD3<Double>) {
        let toward = (windFrom ?? 1.5 * .pi) + .pi, along = sin(toward) * east + cos(toward) * north
        return (along, simd_cross(up, along), up)
    }

    /// How fast the attitude quaternion changes when the body turns at `rate` rad/s about its own axes: half the attitude times the
    /// rate as a pure quaternion.
    static func attitudeRate(_ attitude: SIMD4<Double>, rate: SIMD3<Double>) -> SIMD4<Double> {
        (simd_quatd(vector: attitude) * simd_quatd(ix: rate.x, iy: rate.y, iz: rate.z, r: 0)).vector * 0.5
    }

    /// `stages` from the lowest up, launched as `launch` says, flown for at most `duration` s by steps of `step` s (fifty times longer
    /// under the parachute), the attitude held to `guidance` once off the rail when there is one.
    public static func fly(
        _ stages: [RocketStage], launch: RocketLaunch, duration: Double, step: Double = 1e-3, guidance: RocketPitchProgram? = nil
    ) throws -> Result {
        let atmosphere = launch.atmosphere, ground = RocketGround(launch.earth, height: launch.altitude)
        let pad = ground.pad
        let rail = cos(launch.elevation) * (sin(launch.azimuth) * ground.east + cos(launch.azimuth) * ground.north) + sin(launch.elevation) * ground.up
        let aerodynamics = stages.indices.map { Aerodynamics(stages[$0].airframe) }

        var (time, lowest, ignition) = (0.0, 0, 0.0)
        var state = State(position: pad, velocity: ground.carried(pad), attitude: simd_quatd(from: SIMD3(1, 0, 0), to: rail).vector, rate: .zero)
        var (onRail, liftedOff, deployed, burnedOut) = (true, false, false, stages[0].engine == nil)
        var separateAt: Double?, openAt: Double?, kickedAt: Double?, cutoffAt: Double?
        var events: [Event] = [], samples: [Sample] = []
        var (apogee, apogeeTime, apogeePosition, railExit) = (0.0, 0.0, SIMD3<Double>.zero, 0.0)
        var (fastest, fastestMach, hardest, landing) = (0.0, 0.0, 0.0, duration)
        var budget = SIMD4<Double>.zero, budgetRates = SIMD4<Double>.zero, wasFiring = false
        var lastBurnout = Event(name: "burnout", time: 0, altitude: launch.altitude, speed: 0)
        var (burnoutPosition, burnoutVelocity) = (state.position, state.velocity)
        var (previousRadial, sinceSample) = (0.0, 0.0)

        /// The stack's mass, kg, its centre, m from the nose's tip, its inertia across the axis about that centre, kg·m², and the lowest
        /// stage's vacuum thrust and flow at `t`.
        func mass(_ t: Double) -> (mass: Double, centre: Double, inertia: Double, thrust: Double, flow: Double) {
            var (total, moment, firing) = (0.0, 0.0, (thrust: 0.0, massFlow: 0.0))
            var parts: [(mass: Double, centre: Double, inertia: Double)] = []
            for index in lowest..<stages.count {
                let stage = stages[index]
                var propellant = stage.engine?.propellantMass ?? 0
                if index == lowest, let engine = stage.engine {
                    propellant -= engine.burnt(by: min(t, cutoffAt ?? t) - ignition)
                    // Once burnt out it pushes no more, though its curve still holds its last thrust at the moment of burnout.
                    if !burnedOut { firing = engine.at(t - ignition) }
                }
                parts.append((stage.dryMass, stage.dryCentre, stage.dryInertia))
                parts.append((propellant, stage.propellantCentre, 0))
                total += stage.dryMass + propellant
                moment += stage.dryMass * stage.dryCentre + propellant * stage.propellantCentre
            }
            let centre = moment / total
            let inertia = parts.reduce(0.0) { $0 + $1.inertia + $1.mass * ($1.centre - centre) * ($1.centre - centre) }
            return (total, centre, inertia, firing.thrust, firing.massFlow)
        }

        // The gusts, Dryden's near the ground, held over each step: along the wind (east in still air), across it and up. Their height is
        // kept within the model's 10 to 1000 ft, below it at 10 ft and above it at 1000 ft until the model of medium heights joins
        // (не проверено).
        var gust = try launch.gusts.map { try WorldGusts.Gust($0, height: 3.048, seed: launch.gustSeed) }
        var gusting = SIMD3<Double>.zero
        func gustHeight(_ height: Double) -> Double { min(max(height - launch.altitude, 3.048), 304.8) }

        /// The air's velocity at `position`, `here`: the turning Earth's carry plus the wind, east and north there, plus the gust.
        func airVelocity(at position: SIMD3<Double>, _ here: (height: Double, up: SIMD3<Double>, east: SIMD3<Double>, north: SIMD3<Double>)) -> SIMD3<Double> {
            guard let wind = launch.wind else { return ground.carried(position) + gusting }
            let blowing = wind.velocity(at: here.height - launch.altitude)
            return ground.carried(position) + blowing.x * here.east + blowing.y * here.north + gusting
        }

        /// The gust now in the flight's axes at `here`.
        func gustVelocity(_ here: (height: Double, up: SIMD3<Double>, east: SIMD3<Double>, north: SIMD3<Double>)) -> SIMD3<Double> {
            guard let gust else { return .zero }
            let axes = gustAxes(windFrom: launch.wind?.from, up: here.up, east: here.east, north: here.north), blow = gust.velocity
            return blow.x * axes.along + blow.y * axes.across + blow.z * axes.up
        }

        /// The axis `guidance` holds at `s` and `t`: up, tipping toward its azimuth, then along the velocity through the air; above the
        /// first stage, toward its orbit.
        func commanded(_ s: State, _ t: Double) -> SIMD3<Double>? {
            guard let guidance, !onRail else { return nil }
            let here = ground.place(s.position, t)
            if let target = guidance.orbitAltitude, lowest > 0 { return toward(orbit: target, s, t, height: here.height) }
            guard let kicked = kickedAt else { return here.up }
            if t < kicked + guidance.kickTime {
                let toward = sin(guidance.azimuth) * here.east + cos(guidance.azimuth) * here.north
                let tip = guidance.kick * (t - kicked) / guidance.kickTime
                return cos(tip) * here.up + sin(tip) * toward
            }
            let relative = s.velocity - airVelocity(at: s.position, here)
            return simd_length(relative) > 0 ? simd_normalize(relative) : here.up
        }

        /// s the stages left need to add `needed` m/s, by Tsiolkovsky stage by stage at each one's thrust and flow, with the stages above
        /// it riding along and each dropped at its burnout.
        func timeToGo(_ needed: Double, _ t: Double) -> Double {
            var (left, total) = (needed, 0.0)
            for index in lowest..<stages.count {
                guard let engine = stages[index].engine else { continue }
                let propellant = engine.propellantMass - (index == lowest ? engine.burnt(by: min(t, cutoffAt ?? t) - ignition) : 0)
                let firing = engine.at(index == lowest ? max(t - ignition, 0) : 0)
                guard firing.massFlow > 0, propellant > 0 else { continue }
                let above = stages[(index + 1)...].reduce(0.0) { $0 + $1.dryMass + ($1.engine?.propellantMass ?? 0) }
                let full = stages[index].dryMass + propellant + above, exhaust = firing.thrust / firing.massFlow
                let capacity = exhaust * log(full / (full - propellant))
                if capacity >= left { return total + full / firing.massFlow * (1 - exp(-left / exhaust)) }
                (left, total) = (left - capacity, total + propellant / firing.massFlow)
            }
            return total
        }

        /// An upper stage's axis toward a circle at `target` m: explicit guidance. The stages left reach the circle's speed in a time to
        /// go T; the radial acceleration that brings the height to the target and the climb to rest just then, its own growing linearly,
        /// is 6 (H − h) / T² − 4 ḣ / T. The thrust's share along the radius gives it against gravity less the outward pull of the speed
        /// across; the rest pushes on across.
        func toward(orbit target: Double, _ s: State, _ t: Double, height: Double) -> SIMD3<Double> {
            let distance = simd_length(s.position), radial = s.position / distance
            let climb = simd_dot(s.velocity, radial), across = s.velocity - climb * radial, sideways = simd_length(across)
            let ahead = sideways > 0 ? across / sideways : simd_normalize(simd_cross(SIMD3(0, 0, 1), radial))
            let goal = distance - height + target, circle = (-simd_dot(ground.gravity(radial * goal), radial) * goal).squareRoot()
            let remaining = max(timeToGo(circle - sideways, t), 20)
            let wanted = 6 * (target - height) / (remaining * remaining) - 4 * climb / remaining
            let free = simd_dot(ground.gravity(s.position), radial) + sideways * sideways / distance
            let loaded = mass(t), push = loaded.thrust / loaded.mass
            // Past what the thrust can give, straight along the radius.
            let share = push > 0 ? min(max((wanted - free) / push, -1), 1) : 0
            return share * radial + (1 - share * share).squareRoot() * ahead
        }

        /// The state's rate of change at `t`, and what the flight reads off it: thrust, angle of attack, dynamic pressure, Mach.
        func slope(_ s: State, _ t: Double) -> (State, thrust: Double, attack: Double, dynamic: Double, mach: Double) {
            let here = ground.place(s.position, t)
            let air = atmosphere.at(here.height), loaded = mass(t)
            let gravity = ground.gravity(s.position)
            let thrust = loaded.thrust > 0 ? max(0, loaded.thrust - air.pressure * (stages[lowest].engine?.exitArea ?? 0)) : 0
            let relative = s.velocity - airVelocity(at: s.position, here), speed = simd_length(relative)
            let dynamic = 0.5 * air.density * speed * speed
            if deployed, let chute = stages[lowest].parachute {
                let drag = speed > 0 ? -0.5 * air.density * speed * chute.dragCoefficient * chute.area * relative / loaded.mass : .zero
                return (State(position: s.velocity, velocity: gravity + drag, attitude: .zero, rate: .zero), 0, 0, dynamic, speed / air.speedOfSound)
            }
            let held = commanded(s, t)
            let turn = held.map { simd_quatd(from: SIMD3(1, 0, 0), to: $0) } ?? simd_quatd(vector: simd_normalize(s.attitude))
            let axis = turn.act(SIMD3(1, 0, 0))
            let aero = aerodynamics[lowest]
            let lift = normalForce(relative: relative, axis: axis, dynamic: dynamic, area: aero.area, slope: aero.slope)
            var force = thrust * axis + lift.force
            if speed > 0 { force -= dynamic * aero.area * aero.drag.coefficient(speed: speed, air: air) * relative / speed }
            let attack = lift.attack
            if onRail {
                // Held to the rail, which turns with the Earth: its speed along the rail grows by the push along it, the pad's own swing
                // round the pole (ω × ω × r) and the turning rail's sweep (2 ω × along) carried with it.
                let railNow = ground.inertial(rail, t), swing = ground.carried(ground.carried(s.position))
                let along = simd_dot(s.velocity - ground.carried(s.position), railNow)
                let push = simd_dot(force / loaded.mass + gravity - swing, railNow)
                // Before it lifts off the pad holds it while the push is not up the rail: on a turning Earth rounding leaves its speed
                // along the rail a hair off nought.
                let resting = !liftedOff && push <= 0
                let velocity = resting ? swing : push * railNow + swing + 2 * along * ground.carried(railNow)
                return (State(position: s.velocity, velocity: velocity, attitude: .zero, rate: .zero), thrust, attack, dynamic, speed / air.speedOfSound)
            }
            if held != nil {
                return (State(position: s.velocity, velocity: force / loaded.mass + gravity, attitude: .zero, rate: .zero), thrust, attack, dynamic, speed / air.speedOfSound)
            }
            // The normal force acts at the centre of pressure, (centre − cp) along the axis from the centre of mass; the parts and the
            // exhaust damp the turn across the axis.
            var moment = simd_cross((loaded.centre - aero.centre) * axis, lift.force)
            let spin = turn.act(s.rate), crossing = spin - simd_dot(spin, axis) * axis
            if speed > 0 {
                let damping = aero.parts.reduce(0.0) { $0 + $1.normalForceSlope * ($1.centre - loaded.centre) * ($1.centre - loaded.centre) }
                moment -= dynamic * aero.area / speed * damping * crossing
            }
            let nozzle = stages[lowest].nozzle
            moment -= loaded.flow * (nozzle - loaded.centre) * (nozzle - loaded.centre) * crossing
            var turning = turn.inverse.act(moment) / loaded.inertia
            turning.x = 0
            return (
                State(position: s.velocity, velocity: force / loaded.mass + gravity, attitude: attitudeRate(s.attitude, rate: s.rate), rate: turning), thrust, attack, dynamic,
                speed / air.speedOfSound
            )
        }

        /// m east, north and up of the pad, over the ground that turns with it.
        func offset(_ s: State, _ t: Double) -> SIMD3<Double> {
            let away = ground.earthFixed(s.position, t) - pad
            return SIMD3(simd_dot(away, ground.east), simd_dot(away, ground.north), simd_dot(away, ground.up))
        }
        /// m/s over the ground.
        func groundSpeed(_ s: State) -> Double { simd_length(s.velocity - ground.carried(s.position)) }
        func sample(_ s: State, _ t: Double) -> Sample {
            let reading = slope(s, t)
            return Sample(
                time: t, altitude: ground.place(s.position, t).height, position: offset(s, t), speed: groundSpeed(s), mach: reading.mach,
                mass: mass(t).mass, thrust: reading.thrust, angleOfAttack: reading.attack, dynamicPressure: reading.dynamic)
        }
        func event(_ name: String) {
            events.append(Event(name: name, time: time, altitude: ground.place(state.position, time).height, speed: groundSpeed(state)))
        }

        samples.append(sample(state, 0))
        while time < duration - 1e-12 {
            var dt = min(deployed ? 50 * step : step, duration - time)
            if !burnedOut, let engine = stages[lowest].engine { dt = min(dt, ignition + engine.burnTime - time) }
            for next in [separateAt, openAt].compactMap({ $0 }) where next > time + 1e-12 { dt = min(dt, next - time) }
            let before = state
            gusting = gustVelocity(ground.place(state.position, time))
            let k1 = slope(state, time).0, k2 = slope(state + k1 * (dt / 2), time + dt / 2).0
            let k3 = slope(state + k2 * (dt / 2), time + dt / 2).0, k4 = slope(state + k3 * dt, time + dt).0
            state = state + (k1 + k2 * 2 + k3 * 2 + k4) * (dt / 6)
            state.attitude = simd_normalize(state.attitude)
            time += dt
            if let held = commanded(state, time) { (state.attitude, state.rate) = (simd_quatd(from: SIMD3(1, 0, 0), to: held).vector, .zero) }
            let here = ground.place(state.position, time)
            let moving = state.velocity - ground.carried(state.position), speed = simd_length(moving), altitude = here.height
            try gust?.advance(by: dt, height: gustHeight(altitude), airspeed: simd_length(state.velocity - airVelocity(at: state.position, here)))
            // Off the pad once it moves over the ground: nothing on a still Earth, a hair of rounding on a turning one.
            if !liftedOff, speed > 1e-9 {
                liftedOff = true
                events.append(Event(name: "liftoff", time: time - dt, altitude: altitude, speed: 0))
            }
            if onRail, liftedOff, simd_dot(ground.earthFixed(state.position, time) - pad, rail) >= launch.railLength {
                onRail = false
                railExit = speed
            }
            if let guidance, kickedAt == nil, !onRail, speed >= guidance.riseSpeed { kickedAt = time }
            if !burnedOut, let engine = stages[lowest].engine, time >= ignition + engine.burnTime - 1e-9 {
                burnedOut = true
                event("burnout")
                lastBurnout = events[events.count - 1]
                (burnoutPosition, burnoutVelocity) = (state.position, state.velocity)
                if lowest < stages.count - 1 { separateAt = time + stages[lowest].separation }
            }
            if let at = separateAt, time >= at - 1e-9 {
                (lowest, ignition, separateAt) = (lowest + 1, time, nil)
                burnedOut = stages[lowest].engine == nil
                event("separation")
            }
            // The last stage, steered to its orbit, is cut off once it moves across the radius at the circle's speed there.
            if guidance?.orbitAltitude != nil, lowest > 0, lowest == stages.count - 1, !burnedOut {
                let distance = simd_length(state.position), radial = state.position / distance
                let across = simd_length(state.velocity - simd_dot(state.velocity, radial) * radial)
                if across * across >= -simd_dot(ground.gravity(state.position), radial) * distance {
                    (burnedOut, cutoffAt) = (true, time)
                    event("cutoff")
                    lastBurnout = events[events.count - 1]
                    (burnoutPosition, burnoutVelocity) = (state.position, state.velocity)
                }
            }
            let radial = simd_dot(moving, here.up)
            if liftedOff, altitude - launch.altitude > apogee {
                (apogee, apogeeTime, apogeePosition) = (altitude - launch.altitude, time, offset(state, time))
            }
            if liftedOff, previousRadial > 0, radial <= 0 {
                event("apogee")
                if let chute = stages[lowest].parachute, openAt == nil { openAt = time + chute.delay }
            }
            previousRadial = radial
            if let at = openAt, !deployed, time >= at - 1e-9 {
                deployed = true
                (state.rate, openAt) = (.zero, nil)
                event("parachute")
            }
            let reading = slope(state, time)
            (fastest, fastestMach, hardest) = (max(fastest, speed), max(fastestMach, reading.mach), max(hardest, reading.dynamic))
            // The inertial speed's rate of change split: thrust over mass, less its share off the velocity, less gravity's pull back along
            // it; the air's is what remains of the whole.
            var rates = SIMD4<Double>.zero
            let inertial = simd_length(state.velocity)
            if inertial > 0 {
                let along = state.velocity / inertial, axis = simd_quatd(vector: state.attitude).act(SIMD3(1, 0, 0))
                let push = reading.thrust / mass(time).mass, pull = -simd_dot(ground.gravity(state.position), along)
                let alongAxis = simd_dot(axis, along)
                rates = SIMD4(push, pull, push * alongAxis - pull - simd_dot(reading.0.velocity, along), push * (1 - alongAxis))
            }
            let firing = reading.thrust > 0
            if wasFiring, firing { budget += (budgetRates + rates) * (dt / 2) }
            (budgetRates, wasFiring) = (rates, firing)
            // Back on the ground: the last step cut where it crossed the pad's height. Only coming down: in the step a slow thrust first
            // lifts it the rocket may rise less than a position at the Earth's radius resolves.
            if liftedOff, radial < 0, altitude <= launch.altitude {
                let above = ground.place(before.position, time - dt).height - launch.altitude, share = above / (above - (altitude - launch.altitude))
                state = before + (state + before * -1) * share
                time += dt * (share - 1)
                landing = time
                event("landing")
                samples.append(sample(state, time))
                break
            }
            sinceSample += dt
            if sinceSample >= 0.05 - 1e-9 {
                samples.append(sample(state, time))
                sinceSample = 0
            }
        }
        return Result(
            samples: samples, events: events, apogee: apogee, apogeeTime: apogeeTime, apogeePosition: apogeePosition, burnout: lastBurnout,
            burnoutPosition: burnoutPosition, burnoutVelocity: burnoutVelocity, railExitSpeed: railExit, maxSpeed: fastest, maxMach: fastestMach,
            maxDynamicPressure: hardest, landing: landing, budget: Budget(ideal: budget[0], gravity: budget[1], aerodynamic: budget[2], steering: budget[3]))
    }
}

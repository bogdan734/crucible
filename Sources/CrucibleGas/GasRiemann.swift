import Foundation

/// The exact solution of the Riemann problem for a perfect gas: two uniform states that meet at a plane and are let go send a shock or
/// a fan each way with a contact between them (Toro, Riemann Solvers and Numerical Methods for Fluid Dynamics, chapter 4).
public struct GasRiemann: Equatable, Sendable {
    public struct State: Equatable, Sendable {
        /// kg/m³, m/s along the tube, Pa.
        public var density: Double
        public var velocity: Double
        public var pressure: Double

        public init(density: Double, velocity: Double, pressure: Double) { (self.density, self.velocity, self.pressure) = (density, velocity, pressure) }
    }

    public let left: State
    public let right: State
    public let gamma: Double
    /// The pressure and the velocity between the two waves, the same on both sides of the contact.
    public let pressure: Double
    public let velocity: Double

    /// States that part so fast that a vacuum opens between them are refused.
    public init(left: State, right: State, gamma: Double) throws(GasDynamics.Problem) {
        let (soundLeft, soundRight) = (Self.sound(left, gamma), Self.sound(right, gamma))
        guard 2 * (soundLeft + soundRight) / (gamma - 1) > right.velocity - left.velocity else {
            throw GasDynamics.Problem("the two gases part faster than they can fill the gap: a vacuum opens between them")
        }
        // The velocity each wave gives the gas behind it as a function of the pressure there, and its slope: a shock where the
        // pressure rises, a fan where it falls. Their sum with the states' own difference is nought at the answer: Newton's steps.
        func wave(_ pressure: Double, _ state: State, _ sound: Double) -> (value: Double, slope: Double) {
            if pressure > state.pressure {
                let (a, b) = (2 / ((gamma + 1) * state.density), (gamma - 1) / (gamma + 1) * state.pressure)
                let root = (a / (pressure + b)).squareRoot()
                return ((pressure - state.pressure) * root, root * (1 - (pressure - state.pressure) / (2 * (b + pressure))))
            }
            let ratio = pressure / state.pressure
            return (2 * sound / (gamma - 1) * (pow(ratio, (gamma - 1) / (2 * gamma)) - 1), pow(ratio, -(gamma + 1) / (2 * gamma)) / (state.density * sound))
        }
        var pressure = (left.pressure + right.pressure) / 2
        for _ in 0..<100 {
            let (first, second) = (wave(pressure, left, soundLeft), wave(pressure, right, soundRight))
            let next = max(1e-12 * pressure, pressure - (first.value + second.value + right.velocity - left.velocity) / (first.slope + second.slope))
            let moved = abs(next - pressure)
            pressure = next
            if moved < 1e-14 * pressure { break }
        }
        (self.left, self.right, self.gamma, self.pressure) = (left, right, gamma, pressure)
        velocity = (left.velocity + right.velocity) / 2 + (wave(pressure, right, soundRight).value - wave(pressure, left, soundLeft).value) / 2
    }

    /// m/s of the front of the wave that runs right into the right gas, and of the one that runs left: a shock's own speed, or the
    /// head of a fan.
    public var rightFront: Double { -front(of: State(density: right.density, velocity: -right.velocity, pressure: right.pressure)) }
    public var leftFront: Double { front(of: left) }

    /// The gas on the ray that leaves the plane where the states met at `speed`, m/s: x / t.
    public func state(at speed: Double) -> State {
        // The right side is the left one seen in a mirror.
        if speed <= velocity { return side(left, speed: speed) }
        var mirrored = side(State(density: right.density, velocity: -right.velocity, pressure: right.pressure), speed: -speed, contact: -velocity)
        mirrored.velocity = -mirrored.velocity
        return mirrored
    }

    /// The gas left of the contact on a ray: ahead of the wave untouched, behind it at the contact's pressure and velocity, inside a fan
    /// in between.
    private func side(_ state: State, speed: Double, contact: Double? = nil) -> State {
        let (sound, velocity, ratio) = (Self.sound(state, gamma), contact ?? self.velocity, pressure / state.pressure)
        let share = (gamma - 1) / (gamma + 1)
        if pressure > state.pressure {
            let shock = state.velocity - sound * ((gamma + 1) / (2 * gamma) * ratio + (gamma - 1) / (2 * gamma)).squareRoot()
            return speed <= shock ? state : State(density: state.density * (ratio + share) / (share * ratio + 1), velocity: velocity, pressure: pressure)
        }
        let (head, tail) = (state.velocity - sound, velocity - sound * pow(ratio, (gamma - 1) / (2 * gamma)))
        if speed <= head { return state }
        if speed >= tail { return State(density: state.density * pow(ratio, 1 / gamma), velocity: velocity, pressure: pressure) }
        let fan = 2 / (gamma + 1) + share / sound * (state.velocity - speed)
        return State(
            density: state.density * pow(fan, 2 / (gamma - 1)), velocity: 2 / (gamma + 1) * (sound + (gamma - 1) / 2 * state.velocity + speed),
            pressure: state.pressure * pow(fan, 2 * gamma / (gamma - 1)))
    }

    /// The speed of the front of the wave that runs left into `state`.
    private func front(of state: State) -> Double {
        let (sound, ratio) = (Self.sound(state, gamma), pressure / state.pressure)
        return state.velocity - sound * (pressure > state.pressure ? ((gamma + 1) / (2 * gamma) * ratio + (gamma - 1) / (2 * gamma)).squareRoot() : 1)
    }

    private static func sound(_ state: State, _ gamma: Double) -> Double { (gamma * state.pressure / state.density).squareRoot() }
}

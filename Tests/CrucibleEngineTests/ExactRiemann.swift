import Foundation

/// The exact solution of the Riemann problem of the Euler equations for one ideal gas (Toro, Riemann Solvers and Numerical Methods for
/// Fluid Dynamics, chapter 4): the pressure between the waves by Newton's method, then the state at any x/t. For checking the pipe.
struct ExactRiemann {
    struct State {
        var density: Double
        var velocity: Double
        var pressure: Double
    }

    let left: State
    let right: State
    let gamma: Double

    private func sound(_ state: State) -> Double { (gamma * state.pressure / state.density).squareRoot() }

    /// Toro's f_K(p) and its derivative: the velocity jump across a shock (p above the side's) or a rarefaction.
    private func jump(_ pressure: Double, _ side: State) -> (value: Double, slope: Double) {
        let a = 2 / ((gamma + 1) * side.density), b = (gamma - 1) / (gamma + 1) * side.pressure
        if pressure > side.pressure {
            let root = (a / (pressure + b)).squareRoot()
            return ((pressure - side.pressure) * root, root * (1 - (pressure - side.pressure) / (2 * (pressure + b))))
        }
        let c = sound(side)
        let ratio = pressure / side.pressure
        return (2 * c / (gamma - 1) * (pow(ratio, (gamma - 1) / (2 * gamma)) - 1), pow(ratio, -(gamma + 1) / (2 * gamma)) / (side.density * c))
    }

    /// The pressure and velocity between the two outer waves.
    var star: (pressure: Double, velocity: Double) {
        var pressure = max(1e-6, (left.pressure + right.pressure) / 2)
        for _ in 0..<100 {
            let (l, r) = (jump(pressure, left), jump(pressure, right))
            let change = (l.value + r.value + right.velocity - left.velocity) / (l.slope + r.slope)
            pressure = max(1e-6, pressure - change)
            if abs(change) < 1e-12 * pressure { break }
        }
        let (l, r) = (jump(pressure, left), jump(pressure, right))
        return (pressure, (left.velocity + right.velocity + r.value - l.value) / 2)
    }

    /// The state at `s` = x/t.
    func sample(_ s: Double) -> State {
        let (p, u) = star
        let g1 = (gamma - 1) / (gamma + 1), g2 = (gamma - 1) / (2 * gamma)
        if s <= u {
            let c = sound(left)
            if p > left.pressure {
                let shock = left.velocity - c * ((gamma + 1) / (2 * gamma) * p / left.pressure + g2).squareRoot()
                if s <= shock { return left }
                return State(density: left.density * (p / left.pressure + g1) / (g1 * p / left.pressure + 1), velocity: u, pressure: p)
            }
            let head = left.velocity - c, starSound = c * pow(p / left.pressure, g2)
            if s <= head { return left }
            if s >= u - starSound { return State(density: left.density * pow(p / left.pressure, 1 / gamma), velocity: u, pressure: p) }
            let velocity = 2 / (gamma + 1) * (c + (gamma - 1) / 2 * left.velocity + s)
            let factor = 2 / (gamma + 1) + (gamma - 1) / ((gamma + 1) * c) * (left.velocity - s)
            return State(density: left.density * pow(factor, 2 / (gamma - 1)), velocity: velocity, pressure: left.pressure * pow(factor, 2 * gamma / (gamma - 1)))
        }
        let c = sound(right)
        if p > right.pressure {
            let shock = right.velocity + c * ((gamma + 1) / (2 * gamma) * p / right.pressure + g2).squareRoot()
            if s >= shock { return right }
            return State(density: right.density * (p / right.pressure + g1) / (g1 * p / right.pressure + 1), velocity: u, pressure: p)
        }
        let head = right.velocity + c, starSound = c * pow(p / right.pressure, g2)
        if s >= head { return right }
        if s <= u + starSound { return State(density: right.density * pow(p / right.pressure, 1 / gamma), velocity: u, pressure: p) }
        let velocity = 2 / (gamma + 1) * (-c + (gamma - 1) / 2 * right.velocity + s)
        let factor = 2 / (gamma + 1) - (gamma - 1) / ((gamma + 1) * c) * (right.velocity - s)
        return State(density: right.density * pow(factor, 2 / (gamma - 1)), velocity: velocity, pressure: right.pressure * pow(factor, 2 * gamma / (gamma - 1)))
    }
}

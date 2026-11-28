import Foundation

/// A brushless motor as a direct-current motor of the first order (Drela, "First-Order DC Electric Motor Model",
/// motor1_theory.pdf, MIT): its back voltage is its speed over Kv, its current what the rest of the voltage drives through its
/// resistance, and its torque the current above the no-load current, over Kv — the torque constant being 1 / Kv in SI.
public struct Motor: Sendable, Equatable {
    /// rad/s per volt of back voltage, ohms, and the amperes it draws turning nothing.
    public let velocityConstant: Double
    public let resistance: Double
    public let noLoadCurrent: Double

    /// A motor of `kv` rpm a volt, as motors are sold.
    public init(kv: Double, resistance: Double, noLoadCurrent: Double) {
        (velocityConstant, self.resistance, self.noLoadCurrent) = (kv * .pi / 30, resistance, noLoadCurrent)
    }

    /// Amperes at `speed` rad/s under `voltage`.
    public func current(speed: Double, voltage: Double) -> Double { (voltage - speed / velocityConstant) / resistance }

    /// N·m at the shaft at `speed` rad/s under `voltage`.
    public func torque(speed: Double, voltage: Double) -> Double { (current(speed: speed, voltage: voltage) - noLoadCurrent) / velocityConstant }

    /// The share of the electric power that reaches the shaft at `current` under `voltage`: (1 − I₀/I)(1 − IR/V).
    public func efficiency(current: Double, voltage: Double) -> Double {
        current > noLoadCurrent && voltage > 0 ? (1 - noLoadCurrent / current) * (1 - current * resistance / voltage) : 0
    }

    /// The current of best efficiency under `voltage`, √(I₀V/R), where the losses in the winding and those turning nothing are equal.
    public func bestCurrent(voltage: Double) -> Double { (noLoadCurrent * voltage / resistance).squareRoot() }
}

import Foundation

/// The valves of one cylinder: when they open and shut, their size and lift, and how well the gas passes them.
public struct EngineValves: Equatable, Sendable {
    /// rad: the usual way timing is given, each from the nearest dead centre.
    public var intakeOpensBeforeTop: Double
    public var intakeClosesAfterBottom: Double
    public var exhaustOpensBeforeBottom: Double
    public var exhaustClosesAfterTop: Double
    /// m, each valve.
    public var intakeDiameter: Double
    public var exhaustDiameter: Double
    public var intakeLift: Double
    public var exhaustLift: Double
    /// Valves of each kind on a cylinder.
    public var perCylinder: Int
    /// The share of the curtain area, π D L, that the gas flows through as if through a clean hole.
    public var discharge: Double
    /// rad each cam is turned later than its timing says (below 0, earlier), and the range a phaser may turn it through; with a range
    /// the bench sets the turn of the best torque at each speed.
    public var intakeShift = 0.0
    public var exhaustShift = 0.0
    public var intakeRange: ClosedRange<Double>?
    public var exhaustRange: ClosedRange<Double>?

    public init(
        intakeOpensBeforeTop: Double, intakeClosesAfterBottom: Double, exhaustOpensBeforeBottom: Double, exhaustClosesAfterTop: Double,
        intakeDiameter: Double, exhaustDiameter: Double, intakeLift: Double, exhaustLift: Double, perCylinder: Int, discharge: Double
    ) {
        self.intakeOpensBeforeTop = intakeOpensBeforeTop
        self.intakeClosesAfterBottom = intakeClosesAfterBottom
        self.exhaustOpensBeforeBottom = exhaustOpensBeforeBottom
        self.exhaustClosesAfterTop = exhaustClosesAfterTop
        self.intakeDiameter = intakeDiameter
        self.exhaustDiameter = exhaustDiameter
        self.intakeLift = intakeLift
        self.exhaustLift = exhaustLift
        self.perCylinder = perCylinder
        self.discharge = discharge
    }

    /// Crank angles from the firing top dead centre, over the exhaust and intake strokes that follow it.
    var exhaustOpening: Double { .pi - exhaustOpensBeforeBottom + exhaustShift }
    var exhaustClosing: Double { 2 * .pi + exhaustClosesAfterTop + exhaustShift }
    var intakeOpening: Double { 2 * .pi - intakeOpensBeforeTop + intakeShift }
    var intakeClosing: Double { 3 * .pi + intakeClosesAfterBottom + intakeShift }

    /// m² the gas flows through at `angle`: the curtain π D L while the lift is low, the valve's own disc π D²/4 once the curtain is
    /// larger than the port behind it; the lift rises and falls as half a sine between opening and shutting.
    func intakeArea(at angle: Double) -> Double { area(angle, intakeOpening, intakeClosing, intakeDiameter, intakeLift) }
    func exhaustArea(at angle: Double) -> Double { area(angle, exhaustOpening, exhaustClosing, exhaustDiameter, exhaustLift) }

    private func area(_ angle: Double, _ opening: Double, _ closing: Double, _ diameter: Double, _ lift: Double) -> Double {
        guard angle > opening, angle < closing else { return 0 }
        let curtain = .pi * diameter * lift * sin(.pi * (angle - opening) / (closing - opening))
        return discharge * Double(perCylinder) * min(curtain, .pi / 4 * diameter * diameter)
    }

    /// kg/s through `area` (m²) from the upstream state to the downstream pressure, by the equation of an orifice; choked below
    /// the critical ratio (Heywood eq. C.8 and C.9). Nothing flows uphill.
    static func massFlow(
        area: Double, upstreamPressure: Double, upstreamTemperature: Double, downstreamPressure: Double, gasConstant: Double, gamma: Double
    ) -> Double {
        guard upstreamPressure > downstreamPressure, area > 0 else { return 0 }
        let critical = pow(2 / (gamma + 1), gamma / (gamma - 1))
        let ratio = max(downstreamPressure / upstreamPressure, critical)
        return area * upstreamPressure / (gasConstant * upstreamTemperature).squareRoot() * pow(ratio, 1 / gamma)
            * (2 * gamma / (gamma - 1) * (1 - pow(ratio, (gamma - 1) / gamma))).squareRoot()
    }
}

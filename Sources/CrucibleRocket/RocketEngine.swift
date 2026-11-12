import Foundation

/// What drives a stage: its thrust in vacuum, N, and the mass it burns, kg/s, at times from its ignition, s, straight between them, and
/// its nozzle's exit area, m², on which the air outside presses against the thrust.
public struct RocketEngine: Equatable, Sendable {
    public var times: [Double]
    public var vacuumThrust: [Double]
    public var massFlow: [Double]
    public var exitArea: Double

    public init(times: [Double], vacuumThrust: [Double], massFlow: [Double], exitArea: Double) {
        self.times = times
        self.vacuumThrust = vacuumThrust
        self.massFlow = massFlow
        self.exitArea = exitArea
    }

    /// An engine that holds one thrust and one flow for its burn, as a liquid engine at full throttle.
    public static func steady(thrust: Double, massFlow: Double, burnTime: Double, exitArea: Double) -> RocketEngine {
        RocketEngine(times: [0, burnTime], vacuumThrust: [thrust, thrust], massFlow: [massFlow, massFlow], exitArea: exitArea)
    }

    /// A solid motor's curve, fired in vacuum, held at its first and last points to its ignition and burnout.
    public init(_ curve: RocketSolidMotor.Curve, exitArea: Double) {
        let points = curve.points
        self.init(
            times: [0] + points.map(\.time) + [curve.burnTime], vacuumThrust: [points[0].thrust] + points.map(\.thrust) + [points[points.count - 1].thrust],
            massFlow: [points[0].massFlow] + points.map(\.massFlow) + [points[points.count - 1].massFlow], exitArea: exitArea)
    }

    /// s from ignition to burnout.
    public var burnTime: Double { times.last ?? 0 }

    /// kg it burns in all.
    public var propellantMass: Double { burnt(by: burnTime) }

    /// N in vacuum and kg/s at `time` s from ignition; nothing before it or after burnout.
    public func at(_ time: Double) -> (thrust: Double, massFlow: Double) {
        guard time >= 0, time <= burnTime, let next = times.firstIndex(where: { $0 >= time }) else { return (0, 0) }
        guard next > 0 else { return (vacuumThrust[0], massFlow[0]) }
        let share = (time - times[next - 1]) / (times[next] - times[next - 1])
        return (
            vacuumThrust[next - 1] + share * (vacuumThrust[next] - vacuumThrust[next - 1]), massFlow[next - 1] + share * (massFlow[next] - massFlow[next - 1])
        )
    }

    /// kg burnt from ignition to `time`, exactly for the straight pieces.
    public func burnt(by time: Double) -> Double {
        let end = min(max(time, 0), burnTime)
        var total = 0.0
        for index in 1..<times.count where times[index - 1] < end {
            let upper = min(times[index], end)
            let reached = at(upper).massFlow
            total += (massFlow[index - 1] + reached) / 2 * (upper - times[index - 1])
        }
        return total
    }
}

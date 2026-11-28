import Foundation

/// A propeller's thrust and torque in still air as functions of its speed, worked out once at even steps of rpm and read straight
/// between them: what a flight needs a thousand times a second, where the propeller itself would take milliseconds a call. The
/// air the rotor flies through is not counted: in a climb or a stream a propeller pushes somewhat less than the map says.
public struct RotorMap: Sendable, Equatable {
    /// rad/s apart, and N and N·m at each step from standing.
    public let step: Double
    public let thrust: [Double]
    public let torque: [Double]

    /// `propeller` from standing to `rpm` in `steps` steps.
    public init(_ propeller: Propeller, upTo rpm: Double, steps: Int = 80, air: Propeller.Air = Propeller.Air()) {
        step = rpm * .pi / 30 / Double(steps)
        let points = (1...steps).map { propeller.performance(rpm: Double($0) * rpm / Double(steps), speed: 0, air: air) }
        thrust = [0] + points.map(\.thrust)
        torque = [0] + points.map(\.torque)
    }

    /// The speed, rad/s, at which the propeller pushes `thrust` N: the map read the other way, its thrust rising with the speed.
    public func speed(forThrust wanted: Double) -> Double {
        guard wanted > 0 else { return 0 }
        let index = min(max((thrust.firstIndex { $0 >= wanted } ?? thrust.count - 1) - 1, 0), thrust.count - 2)
        return step * (Double(index) + (wanted - thrust[index]) / (thrust[index + 1] - thrust[index]))
    }

    /// N and N·m at `speed` rad/s; past the map's end, as its last step goes on.
    public func at(_ speed: Double) -> (thrust: Double, torque: Double) {
        let place = max(speed, 0) / step, index = min(Int(place), thrust.count - 2), part = place - Double(index)
        return (thrust[index] + part * (thrust[index + 1] - thrust[index]), torque[index] + part * (torque[index + 1] - torque[index]))
    }
}

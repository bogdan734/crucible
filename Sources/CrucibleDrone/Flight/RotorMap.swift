import Foundation

/// A propeller's thrust and torque as functions of its speed and the axial stream it meets, worked out once at even steps of rpm
/// for each of a few streams and read straight between them: what a flight needs a thousand times a second, where the propeller
/// itself would take milliseconds a call. A multicopter's map is of still air alone: in a climb or a stream a propeller pushes
/// somewhat less than that map says.
public struct RotorMap: Sendable, Equatable {
    /// rad/s apart; the streams the map is worked out at, m/s from nought up; and N and N·m at each step from standing, stream by
    /// stream.
    public let step: Double
    public let streams: [Double]
    public let thrusts: [[Double]]
    public let torques: [[Double]]

    /// `propeller` from standing to `rpm` in `steps` steps, in each of `streams`.
    public init(_ propeller: Propeller, upTo rpm: Double, steps: Int = 80, streams: [Double] = [0], air: Propeller.Air = Propeller.Air()) {
        step = rpm * .pi / 30 / Double(steps)
        self.streams = streams
        let points = streams.map { stream in (1...steps).map { propeller.performance(rpm: Double($0) * rpm / Double(steps), speed: stream, air: air) } }
        thrusts = points.map { [0] + $0.map(\.thrust) }
        torques = points.map { [0] + $0.map(\.torque) }
    }

    /// N and N·m in still air at each step.
    public var thrust: [Double] { thrusts[0] }
    public var torque: [Double] { torques[0] }

    /// The speed, rad/s, at which the propeller pushes `thrust` N in still air: the map read the other way, its thrust rising with
    /// the speed.
    public func speed(forThrust wanted: Double) -> Double {
        guard wanted > 0 else { return 0 }
        let index = min(max((thrust.firstIndex { $0 >= wanted } ?? thrust.count - 1) - 1, 0), thrust.count - 2)
        return step * (Double(index) + (wanted - thrust[index]) / (thrust[index + 1] - thrust[index]))
    }

    /// N and N·m at `speed` rad/s in an axial stream of `stream` m/s; past the map's end in rpm, as its last step goes on, and
    /// beyond its streams, as the nearest.
    public func at(_ speed: Double, stream: Double = 0) -> (thrust: Double, torque: Double) {
        let place = max(speed, 0) / step, index = min(Int(place), thrust.count - 2), part = place - Double(index)
        func read(_ table: [Double]) -> Double { table[index] + part * (table[index + 1] - table[index]) }
        guard streams.count > 1 else { return (read(thrusts[0]), read(torques[0])) }
        let row = min(max((streams.firstIndex { $0 > stream } ?? streams.count - 1) - 1, 0), streams.count - 2)
        let share = min(max((stream - streams[row]) / (streams[row + 1] - streams[row]), 0), 1)
        let (low, high) = ((read(thrusts[row]), read(torques[row])), (read(thrusts[row + 1]), read(torques[row + 1])))
        return (low.0 + share * (high.0 - low.0), low.1 + share * (high.1 - low.1))
    }
}

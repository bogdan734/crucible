import CrucibleGas
import Foundation

/// A fan as its maker's curve tells it: the pressure it adds, Pa, against the flow through it, m³/s, straight between the points.
public struct FanCurve: Sendable, Equatable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public struct Point: Sendable, Equatable {
        public var flow: Double
        public var pressure: Double

        public init(flow: Double, pressure: Double) { (self.flow, self.pressure) = (flow, pressure) }
    }

    /// By rising flow.
    public let points: [Point]

    public init(points: [Point]) throws(Problem) {
        guard points.count >= 2 else { throw Problem("a fan's curve needs two points or more, it has \(points.count)") }
        if let negative = points.first(where: { $0.flow < 0 }) { throw Problem("a fan's curve needs flows of 0 or more, it has \(Self.text(negative.flow)) m3/s") }
        for (before, after) in zip(points, points.dropFirst()) where after.flow <= before.flow {
            throw Problem("a fan's curve needs rising flows, \(Self.text(after.flow)) m3/s comes after \(Self.text(before.flow))")
        }
        self.points = points
    }

    /// The straight curve of a fan known by two numbers: the flow it gives with nothing in its way and the pressure it holds shut off.
    public static func linear(freeFlow: Double, shutOff: Double) throws(Problem) -> FanCurve {
        guard freeFlow > 0, shutOff > 0 else { throw Problem("a fan needs a free flow and a shut-off pressure above 0") }
        return try FanCurve(points: [Point(flow: 0, pressure: shutOff), Point(flow: freeFlow, pressure: 0)])
    }

    public func pressure(at flow: Double) throws(Problem) -> Double {
        guard flow >= points[0].flow, flow <= points[points.count - 1].flow else {
            throw Problem("the fan's curve runs from \(Self.text(points[0].flow)) to \(Self.text(points[points.count - 1].flow)) m3/s, not to \(Self.text(flow))")
        }
        return along(flow)
    }

    /// Where the fan settles in a duct of `area` that loses `loss` dynamic pressures of the air passing it, K ½ρ(Q / A)²: the flow at
    /// which the curve gives just that. A curve that dips and rises again may cross the duct's more than once; this is one crossing.
    public func operatingPoint(loss: Double, area: Double, density: Double) throws(Problem) -> Point {
        let (first, last) = (points[0], points[points.count - 1])
        func duct(_ flow: Double) -> Double { loss * 0.5 * density * (flow / area) * (flow / area) }
        guard duct(first.flow) <= first.pressure else { throw Problem("the duct holds the fan under \(Self.text(first.flow)) m3/s, where its curve starts") }
        guard duct(last.flow) >= last.pressure else { throw Problem("the duct lets the fan past \(Self.text(last.flow)) m3/s, where its curve ends") }
        let flow = GasDynamics.root(between: first.flow, and: last.flow) { along($0) > duct($0) }
        return Point(flow: flow, pressure: duct(flow))
    }

    static func text(_ value: Double) -> String { String(format: "%g", value) }

    /// The curve at a flow within its points.
    private func along(_ flow: Double) -> Double {
        let after = points.firstIndex { $0.flow >= flow } ?? points.count - 1
        guard after > 0 else { return points[0].pressure }
        let (low, high) = (points[after - 1], points[after])
        return low.pressure + (high.pressure - low.pressure) * (flow - low.flow) / (high.flow - low.flow)
    }
}

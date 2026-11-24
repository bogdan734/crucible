import Foundation

/// What a tank's run says in numbers, for a tank `width` m across.
public struct TankReport: Sendable {
    public let setup: FoamTank.Setup
    public let width: Double
    public let result: FoamTank.Result

    public init(setup: FoamTank.Setup, width: Double, result: FoamTank.Result) { (self.setup, self.width, self.result) = (setup, width, result) }

    /// m² of liquid in the slice at each time written.
    private var areas: [Double] { result.depths.map { $0.reduce(0, +) * setup.length / Double(setup.cells) } }

    /// kg of liquid at the start.
    public var mass: Double { setup.liquid.density * (areas.first ?? 0) * width }

    /// The deepest the liquid stood at the left and the right wall, m over the floor, and when, s.
    public var left: (depth: Double, time: Double) { deepest { $0.first ?? 0 } }
    public var right: (depth: Double, time: Double) { deepest { $0.last ?? 0 } }

    /// The strongest push along the tank on its walls, N, to +x when positive, and when; nought when the solver wrote none.
    public var strongest: FoamTank.Sample {
        let peak = result.force.max { abs($0.value) < abs($1.value) } ?? FoamTank.Sample(time: 0, value: 0)
        return FoamTank.Sample(time: peak.time, value: peak.value * width)
    }

    /// N the walls were pushed with along the tank on average over the run.
    public var meanPush: Double {
        guard let first = result.force.first, let last = result.force.last, last.time > first.time else { return 0 }
        let impulse = zip(result.force, result.force.dropFirst()).reduce(0) { $0 + ($1.0.value + $1.1.value) / 2 * ($1.1.time - $1.0.time) }
        return impulse / (last.time - first.time) * width
    }

    /// s the first wave took as the surface swung; nil when it did not swing through twice.
    public var period: Double? { FoamTank.period(times: result.times, values: result.depths.map { FoamTank.mode($0, number: 1) }) }

    /// s the first wave takes by the linear theory, the liquid spread level.
    public var theoryPeriod: Double {
        FoamTank.wavePeriod(number: 1, length: setup.length, depth: (areas.first ?? 0) / setup.length, gravity: setup.gravity)
    }

    /// The share of the liquid that left over the tank's top by the end.
    public var spilled: Double {
        guard let start = areas.first, let end = areas.last, start > 0 else { return 0 }
        return max(0, 1 - end / start)
    }

    /// s when a falling column's front reached the far wall: the liquid there a hundredth of the column's height over the level; nil
    /// without a column or when the front did not get there.
    public var arrival: Double? {
        guard let column = setup.column else { return nil }
        let mark = setup.level + 0.01 * (column.height - setup.level)
        return zip(result.times, result.depths).first { ($0.1.last ?? 0) > mark }?.0
    }

    private func deepest(_ wall: ([Double]) -> Double) -> (depth: Double, time: Double) {
        zip(result.depths.map(wall), result.times).max { $0.0 < $1.0 } ?? (0, 0)
    }
}

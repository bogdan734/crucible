import CrucibleWorld
import Foundation

/// The way round a lap as the car meets it: stretches one after another, each with its length, how sharply it bends, how steeply it
/// climbs and how high it lies (for the thickness of the air), the last running back into the first on a closed track.
public struct LapTrack: Sendable, Equatable {
    /// m.
    public let lengths: [Double]
    /// 1/m, never negative.
    public let curvatures: [Double]
    /// Rise over run, up positive.
    public let gradients: [Double]
    /// m above sea level.
    public let altitudes: [Double]
    public let isClosed: Bool

    public init(lengths: [Double], curvatures: [Double], gradients: [Double], altitudes: [Double], isClosed: Bool) throws(LapSimulation.Failure) {
        guard lengths.count >= 2, [curvatures.count, gradients.count, altitudes.count].allSatisfy({ $0 == lengths.count }) else {
            throw LapSimulation.Failure("a track has two stretches or more, each with its length, bend, gradient and altitude")
        }
        guard lengths.allSatisfy({ $0.isFinite && $0 > 0 }), curvatures.allSatisfy({ $0.isFinite && $0 >= 0 }),
            gradients.allSatisfy(\.isFinite), altitudes.allSatisfy(\.isFinite)
        else { throw LapSimulation.Failure("a stretch has a length above zero, a bend of zero or more and numbers for its gradient and altitude") }
        (self.lengths, self.curvatures, self.gradients, self.altitudes, self.isClosed) = (lengths, curvatures, gradients, altitudes, isClosed)
    }

    /// The road cut into stretches of its length over the number of `step` m it holds: the bend at each point read over `window` m
    /// (`WorldRoad.curvatures`), the gradient the central difference of `heights`, one for each step along the road as
    /// `WorldRoad.heights` gives them (one-sided at the two ends of an open road), the altitude the height itself.
    public init(road: WorldRoad, heights: [Double], step: Double, window: Double) throws(LapSimulation.Failure) {
        let bends: [Double]
        do { bends = try road.curvatures(step: step, window: window) } catch { throw LapSimulation.Failure("the road cannot be read: \(error)") }
        guard bends.count == heights.count else {
            throw LapSimulation.Failure("\(heights.count) heights for \(bends.count) points of the road: read them with the same step")
        }
        let count = bends.count, closed = road.isClosed
        let climbs = heights.indices.map { index -> Double in
            guard count > 1 else { return 0 }
            let (before, after) = closed ? ((index + count - 1) % count, (index + 1) % count) : (max(index - 1, 0), min(index + 1, count - 1))
            return (heights[after] - heights[before]) / (closed ? 2 : Double(after - before)) / step
        }
        try self.init(
            lengths: Array(repeating: count > 0 ? road.length / Double(count) : 0, count: count), curvatures: bends, gradients: climbs,
            altitudes: heights, isClosed: closed)
    }
}

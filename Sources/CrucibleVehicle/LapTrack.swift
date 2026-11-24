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

    /// The stretches of a line down a closed road, each climbing the central difference of the `heights` (one for each stretch, as
    /// `WorldRoad.heights` gives them every `step` m of the road's middle) either side of it, at the height itself.
    public init(line: WorldLine, heights: [Double], step: Double) throws(LapSimulation.Failure) {
        let count = line.lengths.count
        guard heights.count == count else {
            throw LapSimulation.Failure("\(heights.count) heights for \(count) stretches of the line: read them with the same step")
        }
        let climbs = heights.indices.map { (heights[($0 + 1) % count] - heights[($0 + count - 1) % count]) / (2 * step) }
        try self.init(lengths: line.lengths, curvatures: line.curvatures, gradients: climbs, altitudes: heights, isClosed: true)
    }
}

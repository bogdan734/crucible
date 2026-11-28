import Foundation

/// A machine's roofline (Williams, Waterman and Patterson, 2009): the work it does in a cycle is no more than it computes with
/// every unit busy, and no more than its memory feeds it — the bytes moved in a cycle times the work done on each byte.
public struct Roofline: Sendable, Equatable {
    /// Operations a cycle at the machine's best, and bytes a cycle to and from its memory.
    public var peak: Double
    public var bandwidth: Double

    public init(peak: Double, bandwidth: Double) { (self.peak, self.bandwidth) = (peak, bandwidth) }

    /// The most operations a cycle for work that does `intensity` of them to each byte it moves.
    public func rate(intensity: Double) -> Double { min(peak, bandwidth * intensity) }
}

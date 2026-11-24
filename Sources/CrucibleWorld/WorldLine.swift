/// A path down a closed road as a car drives it: a stretch for every `step` m of the road's middle, the stretches in the order of the
/// middle's points (and of its `heights`), each with its length and how sharply it bends.
public struct WorldLine: Sendable, Equatable {
    /// m: from each point of the path to the next, the last back to the first.
    public let lengths: [Double]
    /// 1/m, never negative: the circle through each point of the path and the two beside it.
    public let curvatures: [Double]
}

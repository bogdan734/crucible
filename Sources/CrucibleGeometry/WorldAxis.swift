import simd

/// One of the three axes of the world, which the section plane, the move arrows and the exploded view are laid along.
public enum WorldAxis: Int, CaseIterable, Sendable {
    case x, y, z

    public var letter: String { ["X", "Y", "Z"][rawValue] }

    public var direction: SIMD3<Double> {
        var direction = SIMD3<Double>.zero
        direction[rawValue] = 1
        return direction
    }
}

import simd

/// A plane that cuts the model on one side: what lies beyond it is not drawn, and where the plane meets a solid the solid
/// shows a hatched face. The plane is perpendicular to a world axis.
public struct ViewportSection: Equatable, Sendable {
    public enum Axis: Int, CaseIterable, Sendable {
        case x, y, z

        public var letter: String { ["X", "Y", "Z"][rawValue] }
    }

    public var axis: Axis
    /// Where the plane stands on its axis, world metres.
    public var offset: Double
    /// Cuts away the side towards lower values of the axis instead of the side towards higher ones.
    public var flipped: Bool

    public init(axis: Axis, offset: Double, flipped: Bool = false) {
        self.axis = axis
        self.offset = offset
        self.flipped = flipped
    }

    /// The plane as the shader takes it: the normal of the side that is cut away, and where the plane stands along it.
    var clip: SIMD4<Float> {
        let sign: Float = flipped ? -1 : 1
        var normal = SIMD3<Float>.zero
        normal[axis.rawValue] = sign
        return SIMD4(normal, sign * Float(offset))
    }

    /// What the shader takes for no section: a plane no point is beyond.
    static let none = SIMD4<Float>(0, 0, 0, 1e9)
}

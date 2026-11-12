/// What a rocket's numbers cannot be.
public enum RocketError: Error, Equatable, Sendable {
    /// A peroxide's strength, the share of H₂O₂ by mass, outside 0 to 1.
    case strength(Double)
    /// A nozzle's exit narrower than its throat.
    case areaRatio(Double)
}

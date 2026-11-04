/// A physical value stored in SI units.
public struct Quantity: Hashable, Codable, Sendable {
    public var si: Double
    public var dimension: Dimension

    public init(si: Double, dimension: Dimension) {
        self.si = si
        self.dimension = dimension
    }
}

/// Canonical id of a unit in `UnitCatalog` (for example `bar`, `km/h`, `degC`).
public struct UnitSymbol: Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let id: String

    public init(_ id: String) { self.id = id }
    public init(stringLiteral value: String) { self.id = value }
}

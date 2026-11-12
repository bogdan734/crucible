/// A joint of an assembly marked as welded: the bonded face between two parts is then a full-penetration weld, judged by EN 1993-1-9
/// for the category the user names from its tables 8.1 to 8.10. Pa.
public struct CADWeld: Equatable, Sendable {
    public var between: [String]
    /// Δσ_C: 71 MPa, a transverse butt weld made from one side, unless said.
    public var category: Double
    /// Δτ_C: 80 MPa unless said.
    public var shearCategory: Double

    public init(between: [String], category: Double = 71e6, shearCategory: Double = 80e6) {
        self.between = between
        self.category = category
        self.shearCategory = shearCategory
    }
}

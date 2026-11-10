import Foundation

/// What a solid is made of, as a strength study needs it. SI throughout.
public struct CADMaterial: Equatable, Sendable {
    public var name: String
    /// Young's modulus, Pa.
    public var youngs: Double
    public var poisson: Double
    /// kg/m³.
    public var density: Double
    /// Tensile yield strength, Pa: where the material starts to stay bent.
    public var yieldStrength: Double

    public init(name: String, youngs: Double, poisson: Double, density: Double, yieldStrength: Double) {
        self.name = name
        self.youngs = youngs
        self.poisson = poisson
        self.density = density
        self.yieldStrength = yieldStrength
    }

    /// What is wrong with the numbers before a solver sees them; nil when they can be used.
    func problem() -> String? {
        let numbers = [youngs, density, yieldStrength]
        guard numbers.allSatisfy({ $0 > 0 && $0.isFinite }) && poisson > 0 && poisson < 0.5 else {
            return "material \(name) needs a positive modulus, density and yield strength and a Poisson's ratio between 0 and 0.5"
        }
        return nil
    }
}

/// The materials the chat and the window can name. Typical handbook values for the grade in the comment, not checked against
/// a supplier's data sheet (не проверено): steel from Eurocode 3 (EN 1993-1-1, 3.2.6; the yield of S235 from EN 10025-2),
/// the others from MatWeb's entry for the grade. A real part needs the numbers of its own supplier.
public enum CADMaterials {
    public static let all: [CADMaterial] = [
        CADMaterial(name: "steel", youngs: 210e9, poisson: 0.30, density: 7850, yieldStrength: 235e6),  // S235
        CADMaterial(name: "stainless steel", youngs: 193e9, poisson: 0.29, density: 8000, yieldStrength: 215e6),  // 304, annealed
        CADMaterial(name: "aluminium", youngs: 68.9e9, poisson: 0.33, density: 2700, yieldStrength: 276e6),  // 6061-T6
        CADMaterial(name: "titanium", youngs: 113.8e9, poisson: 0.342, density: 4430, yieldStrength: 880e6),  // Ti-6Al-4V, annealed
        CADMaterial(name: "ABS", youngs: 2.3e9, poisson: 0.35, density: 1050, yieldStrength: 40e6),  // general purpose
    ]

    /// The material called `name`, whatever its case and the spaces round it.
    public static func named(_ name: String) -> CADMaterial? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        return all.first { $0.name.lowercased() == wanted }
    }
}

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
    /// Thermal conductivity, W/(m K): how well heat runs through it. Nil for a material given without it, which cannot be heated.
    public var conductivity: Double?
    /// Linear thermal expansion, 1/K: how much longer it grows for each kelvin. Nil for a material given without it.
    public var expansion: Double?
    /// Specific heat, J/(kg K).
    public var specificHeat: Double?

    public init(
        name: String, youngs: Double, poisson: Double, density: Double, yieldStrength: Double, conductivity: Double? = nil, expansion: Double? = nil,
        specificHeat: Double? = nil
    ) {
        self.name = name
        self.youngs = youngs
        self.poisson = poisson
        self.density = density
        self.yieldStrength = yieldStrength
        self.conductivity = conductivity
        self.expansion = expansion
        self.specificHeat = specificHeat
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
/// a supplier's data sheet (не проверено): steel from Eurocode 3 (EN 1993-1-1, 3.2.6, which gives the expansion too; the yield of S235
/// from EN 10025-2; the conductivity and the specific heat from the formulas of EN 1993-1-2, 3.4.1, at 20 C), the others from MatWeb's
/// entry for the grade, the thermal ones at room temperature. A real part needs the numbers of its own supplier.
public enum CADMaterials {
    public static let all: [CADMaterial] = [
        CADMaterial(name: "steel", youngs: 210e9, poisson: 0.30, density: 7850, yieldStrength: 235e6, conductivity: 53.3, expansion: 12e-6, specificHeat: 440),  // S235
        CADMaterial(  // 304, annealed
            name: "stainless steel", youngs: 193e9, poisson: 0.29, density: 8000, yieldStrength: 215e6, conductivity: 16.2, expansion: 17.3e-6, specificHeat: 500),
        CADMaterial(  // 6061-T6
            name: "aluminium", youngs: 68.9e9, poisson: 0.33, density: 2700, yieldStrength: 276e6, conductivity: 167, expansion: 23.6e-6, specificHeat: 896),
        CADMaterial(  // Ti-6Al-4V, annealed
            name: "titanium", youngs: 113.8e9, poisson: 0.342, density: 4430, yieldStrength: 880e6, conductivity: 6.7, expansion: 8.6e-6, specificHeat: 526),
        CADMaterial(name: "ABS", youngs: 2.3e9, poisson: 0.35, density: 1050, yieldStrength: 40e6, conductivity: 0.17, expansion: 90e-6, specificHeat: 1400),  // general purpose; grades vary
    ]

    /// The material called `name`, whatever its case and the spaces round it.
    public static func named(_ name: String) -> CADMaterial? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        return all.first { $0.name.lowercased() == wanted }
    }
}

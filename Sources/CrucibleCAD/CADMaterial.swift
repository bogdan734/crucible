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
    /// How much of its yield it keeps when hot; nil for a material with no table, whose room-temperature yield is then an upper bound.
    public var hot: CADHotStrength?
    /// What a fatigue study needs of it; nil for a material whose endurance is not known here.
    public var fatigue: CADFatigueData?
    /// What kind of material it is, which says what the air and the years do to it; nil for a material of one's own.
    public var family: CADFamily?
    /// What is said with every answer that uses it: what is odd about a card's numbers.
    public var notes: [String]

    public init(
        name: String, youngs: Double, poisson: Double, density: Double, yieldStrength: Double, conductivity: Double? = nil, expansion: Double? = nil,
        specificHeat: Double? = nil, hot: CADHotStrength? = nil, fatigue: CADFatigueData? = nil, family: CADFamily? = nil, notes: [String] = []
    ) {
        self.name = name
        self.youngs = youngs
        self.poisson = poisson
        self.density = density
        self.yieldStrength = yieldStrength
        self.conductivity = conductivity
        self.expansion = expansion
        self.specificHeat = specificHeat
        self.hot = hot
        self.fatigue = fatigue
        self.family = family
        self.notes = notes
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

/// The kinds of material whose corrosion, creep and ageing `CADEnvironmentRules` knows.
public enum CADFamily: Sendable {
    case carbonSteel, stainlessSteel, aluminium, titanium, abs
}

/// The materials the chat and the window can name. Typical handbook values for the grade in the comment, not checked against
/// a supplier's data sheet (не проверено): steel from Eurocode 3 (EN 1993-1-1, 3.2.6, which gives the expansion too; the yield of S235
/// from EN 10025-2; the conductivity and the specific heat from the formulas of EN 1993-1-2, 3.4.1, at 20 C), the others from MatWeb's
/// entry for the grade, the thermal ones at room temperature. A real part needs the numbers of its own supplier. The shares of the yield
/// kept when hot are from `docs/research/2026-11-12-s10-life-note.md` §1, written from memory of the codes and not checked against their
/// text (не проверено); titanium has none until they are read from MMPDS.
public enum CADMaterials {
    public static let all: [CADMaterial] = [
        CADMaterial(  // S235
            name: "steel", youngs: 210e9, poisson: 0.30, density: 7850, yieldStrength: 235e6, conductivity: 53.3, expansion: 12e-6, specificHeat: 440,
            hot: CADHotStrength(
                [(20, 1), (100, 1), (200, 0.89), (300, 0.78), (400, 0.65), (500, 0.53), (600, 0.30), (700, 0.13), (800, 0.07), (900, 0.05)],
                source: "EN 1993-1-2, Annex E, 0.2 % proof strength of carbon steel; from memory of the code, not checked against its text"),
            fatigue: CADFatigueData(
                ultimate: 360e6, endurance: 180e6, enduranceCycles: 1e6, limit: true, aluminium: false,
                source: "R_m 360 MPa, the least EN 10025-2 asks of S235; endurance 0.5 R_m (Shigley); not checked"),
            family: .carbonSteel),
        CADMaterial(  // 304, annealed
            name: "stainless steel", youngs: 193e9, poisson: 0.29, density: 8000, yieldStrength: 215e6, conductivity: 16.2, expansion: 17.3e-6, specificHeat: 500,
            hot: CADHotStrength(
                [(20, 1), (100, 0.82), (200, 0.68), (300, 0.64), (400, 0.60), (500, 0.54), (600, 0.49), (700, 0.40), (800, 0.27), (900, 0.14)],
                source: "EN 1993-1-2, Annex C, 0.2 % proof strength of 1.4301; from memory of the code, not checked against its text"),
            fatigue: CADFatigueData(
                ultimate: 505e6, endurance: 252.5e6, enduranceCycles: 1e6, limit: true, aluminium: false,
                source: "R_m 505 MPa (MatWeb, 304 annealed); endurance 0.5 R_m (Shigley); not checked"),
            family: .stainlessSteel),
        CADMaterial(  // 6061-T6
            name: "aluminium", youngs: 68.9e9, poisson: 0.33, density: 2700, yieldStrength: 276e6, conductivity: 167, expansion: 23.6e-6, specificHeat: 896,
            hot: CADHotStrength(
                [(20, 1), (100, 0.95), (150, 0.91), (200, 0.79), (250, 0.55), (300, 0.31), (350, 0.10), (550, 0)],
                source: "EN 1999-1-2, Table 1a, 6061-T6 for up to 2 hours; from memory of the code, not checked against its text"),
            fatigue: CADFatigueData(
                ultimate: 310e6, endurance: 96.5e6, enduranceCycles: 5e8, limit: false, aluminium: true,
                source: "ASM data sheet of 6061-T6: 96.5 MPa for 5e8 reversed cycles, R_m 310 MPa"),
            family: .aluminium),
        CADMaterial(  // Ti-6Al-4V, annealed
            name: "titanium", youngs: 113.8e9, poisson: 0.342, density: 4430, yieldStrength: 880e6, conductivity: 6.7, expansion: 8.6e-6, specificHeat: 526,
            fatigue: CADFatigueData(
                ultimate: 950e6, endurance: 510e6, enduranceCycles: 1e7, limit: true, aluminium: false,
                source: "ASM data sheet of Ti-6Al-4V annealed: 510 MPa for 1e7 cycles unnotched, R_m 950 MPa"),
            family: .titanium),
        CADMaterial(  // general purpose; grades vary
            name: "ABS", youngs: 2.3e9, poisson: 0.35, density: 1050, yieldStrength: 40e6, conductivity: 0.17, expansion: 90e-6, specificHeat: 1400,
            hot: CADHotStrength(
                [(20, 1), (80, 25.0 / 85)],
                source: "a rough estimate, (105 - T) / 85 toward the glass transition near 105 C, and nothing past 80 C; not checked"),
            family: .abs),
    ]

    /// The material called `name`, whatever its case and the spaces round it.
    public static func named(_ name: String) -> CADMaterial? {
        let wanted = name.trimmingCharacters(in: .whitespaces).lowercased()
        return all.first { $0.name.lowercased() == wanted }
    }
}

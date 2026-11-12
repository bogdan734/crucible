import Foundation

/// Sliding wear by Archard (1953), `V = K F s / H`, by `docs/research/2026-11-12-s10-life-note.md` §4: `F` the force pressing the faces
/// together, `s` the distance slid, `H` the indentation hardness of the softer body and `K` the wear coefficient, which holds all that is not
/// understood. `K` by lubrication and by how readily the two metals alloy is Rabinowicz's (Wear Control Handbook, 1980); the Brinell
/// hardnesses are MatWeb's typical values for the grades of `CADMaterials`. Both are written from memory and not checked against their
/// sources (не проверено). A published `K` moves by a factor of 3 either way with load, speed and cleanliness, so a wear is a decade.
public enum CADWearRules {
    /// How the faces are oiled: dry; poor, a smear or an oil-starved face; good, oiled; excellent, a full film of oil.
    public enum Lubrication: String, CaseIterable, Sendable {
        case dry, poor, good, excellent
    }

    /// How readily two metals alloy, which is how readily they weld where they touch and tear: the same metal, metals that dissolve in
    /// each other, those that partly do, and those that do not.
    public enum Pairing: String, CaseIterable, Sendable {
        case identical, compatible, partly, incompatible
    }

    /// The factor by which `K` moves either way.
    public static let scatter = 3.0

    /// Rabinowicz's `K` for the lubrication and the pairing.
    public static func coefficient(_ lubrication: Lubrication, _ pairing: Pairing) -> Double {
        let table: [Lubrication: [Double]] = [
            .dry: [1500, 500, 100, 15], .poor: [300, 100, 20, 3], .good: [30, 10, 2, 0.3], .excellent: [1, 0.3, 0.1, 0.03],
        ]
        let column = Pairing.allCases.firstIndex(of: pairing) ?? 0
        return (table[lubrication]?[column] ?? .nan) * 1e-6
    }

    /// How two metals pair, as far as the table knows: the same metal is identical, and so are carbon and stainless steel, both iron,
    /// the safe side; steel of either kind on aluminium or titanium is compatible. Nil for the rest and for a plastic.
    public static func pairing(_ a: CADFamily, _ b: CADFamily) -> Pairing? {
        let iron: Set<CADFamily> = [.carbonSteel, .stainlessSteel]
        guard a != .abs, b != .abs else { return nil }
        if a == b || (iron.contains(a) && iron.contains(b)) { return .identical }
        if iron.contains(a) != iron.contains(b) { return .compatible }
        return nil
    }

    /// Brinell hardness, kgf/mm²: S235, 304, 6061-T6, Ti-6Al-4V; nil for a plastic, whose wear needs other numbers.
    public static func brinell(_ family: CADFamily) -> Double? {
        switch family {
        case .carbonSteel: 120
        case .stainlessSteel: 123
        case .aluminium: 95
        case .titanium: 334
        case .abs: nil
        }
    }

    /// The indentation hardness, Pa, of a Brinell hardness: kgf/mm² in pascals.
    public static func hardness(brinell: Double) -> Double { brinell * 9.80665e6 }

    /// m³ worn by `force` N over `distance` m on a softer body of `hardness` Pa at the coefficient `coefficient`.
    public static func volume(coefficient: Double, force: Double, distance: Double, hardness: Double) -> Double {
        coefficient * force * distance / hardness
    }
}

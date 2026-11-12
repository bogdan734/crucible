/// Fuels to start from, each with where its ratings and its make-up come from. Petrol of every grade stands in by one toluene
/// reference fuel (isooctane, n-heptane and toluene by volume): its atoms, heat and density are petrol's within a few percent, and the
/// grades differ by their ratings, which are what is measured on them. Diesel and kerosene stand in by NASA's Jet-A, C12H23.
public enum ChemFuels {
    /// Finds a fuel by its name or any of its names, in any case.
    public static func named(_ name: String) -> ChemFuel? {
        let key = name.lowercased()
        return all.first { $0.name.lowercased() == key || $0.aliases.contains { $0.lowercased() == key } }
    }

    private static func substance(_ name: String) -> ChemSubstance {
        guard let found = ChemSubstances.named(name) else { preconditionFailure("the table lacks \(name)") }
        return found
    }

    /// Petrol by volume, and the share of ethanol in it, by volume.
    private static func petrol(ethanol: Double = 0) -> ChemMixture {
        let reference: [(String, Double)] = [("isooctane", 0.55), ("n-heptane", 0.15), ("toluene", 0.30)]
        return ChemMixture(reference.map { (substance($0.0), $0.1 * (1 - ethanol)) } + (ethanol > 0 ? [(substance("ethanol"), ethanol)] : []), basis: .volume)
    }

    private static let referenceFuel = "make-up: a toluene reference fuel standing for petrol, isooctane 55 %, n-heptane 15 %, toluene 30 % by volume"

    private static func grade(_ ron: Double, _ mon: Double, aliases: [String], ratings source: String) -> ChemFuel {
        ChemFuel(
            name: String(format: "%.0f", ron), aliases: aliases, mixture: petrol(), state: .liquid, ratings: .init(ron: ron, mon: mon),
            source: "\(source); \(referenceFuel); as remembered: не проверено")
    }

    public static let all: [ChemFuel] = [
        grade(92, 83, aliases: ["petrol 92", "gasoline 92", "бензин 92", "АИ-92", "ai-92"], ratings: "RON 92, MON 83: the least GOST 32513 asks of AI-92"),
        grade(
            95, 85, aliases: ["petrol 95", "gasoline 95", "бензин 95", "АИ-95", "ai-95", "petrol", "gasoline", "бензин", "EN 228"],
            ratings: "RON 95, MON 85: the least EN 228 asks"),
        grade(98, 88, aliases: ["petrol 98", "бензин 98", "АИ-98", "super plus"], ratings: "RON 98, MON 88: EN 228 super plus"),
        grade(100, 88, aliases: ["petrol 100", "бензин 100", "АИ-100"], ratings: "RON 100, MON 88: premium grades as sold"),
        ChemFuel(
            name: "E10", aliases: ["petrol E10", "бензин E10", "SP95-E10"], mixture: petrol(ethanol: 0.1), state: .liquid,
            ratings: .init(ron: 95, mon: 85), source: "EN 228 E10: up to 10 % ethanol by volume, RON 95, MON 85; \(referenceFuel); as remembered: не проверено"),
        ChemFuel(
            name: "E85", aliases: ["ethanol 85", "биоэтанол E85"], mixture: petrol(ethanol: 0.85), state: .liquid, ratings: .init(ron: 104, mon: 88),
            source: "EN 15293 allows 50 to 85 % ethanol by volume, here 85 %; RON 104, MON 88 as commonly quoted; \(referenceFuel); as remembered: не проверено"),
        ChemFuel(
            name: "diesel", aliases: ["дизель", "дизельное топливо", "ДТ", "EN 590"], mixture: ChemMixture([(substance("Jet-A"), 1)], basis: .mass),
            state: .liquid, ratings: .init(cetane: 51),
            source: "EN 590: cetane number 51 at least; make-up: NASA's Jet-A, C12H23, standing for diesel; as remembered: не проверено"),
        ChemFuel(
            name: "winter diesel", aliases: ["зимний дизель", "ДТ зимнее", "arctic diesel"], mixture: ChemMixture([(substance("Jet-A"), 1)], basis: .mass),
            state: .liquid, ratings: .init(cetane: 48),
            source: "EN 590 arctic classes: cetane number 47 to 49, here 48; make-up: NASA's Jet-A, C12H23; as remembered: не проверено"),
        ChemFuel(
            name: "CNG", aliases: ["natural gas", "природный газ", "метан", "КПГ"],
            mixture: ChemMixture([(substance("CH4"), 0.94), (substance("C2H6"), 0.04), (substance("C3H8"), 0.01), (substance("N2"), 0.01)], basis: .mole),
            state: .gas, ratings: .init(ron: 120, mon: 120, methane: 80),
            source: "a typical pipeline gas by mole: methane 94 %, ethane 4 %, propane 1 %, nitrogen 1 %; RON and MON 120, methane number 80; as remembered: не проверено"),
        ChemFuel(
            name: "LPG", aliases: ["propane-butane", "пропан-бутан", "автогаз", "СУГ"],
            mixture: ChemMixture([(substance("C3H8"), 0.6), (substance("C4H10"), 0.4)], basis: .mass), state: .gas, ratings: .init(ron: 107, mon: 93),
            source: "propane 60 %, butane 40 % by mass (EN 589 lets it vary); RON 107, MON 93; as remembered: не проверено"),
        ChemFuel(
            name: "hydrogen", aliases: ["водород", "H2"], mixture: ChemMixture([(substance("H2"), 1)], basis: .mass), state: .gas,
            source: "pure hydrogen; no octane number: any hot spot lights it, so pre-ignition and backfire are flagged instead of a knock limit"),
        ChemFuel(
            name: "methanol", aliases: ["метанол", "M100"], mixture: ChemMixture([(substance("CH3OH"), 1)], basis: .mass), state: .liquid,
            ratings: .init(ron: 108.7, mon: 88.6), source: "pure methanol; RON 108.7, MON 88.6; as remembered: не проверено"),
        ChemFuel(
            name: "ethanol", aliases: ["этанол", "спирт", "E100"], mixture: ChemMixture([(substance("C2H5OH"), 1)], basis: .mass), state: .liquid,
            ratings: .init(ron: 108.6, mon: 89.7), source: "pure ethanol; RON 108.6, MON 89.7; as remembered: не проверено"),
    ]
}

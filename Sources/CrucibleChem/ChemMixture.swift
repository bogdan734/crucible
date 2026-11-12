/// Substances shared out by mass, by volume or by mole: a fuel of one's own, a coolant, a blend.
public struct ChemMixture: Equatable, Sendable {
    public enum Basis: String, CaseIterable, Sendable { case mass, volume, mole }

    public struct Part: Equatable, Sendable {
        public var substance: ChemSubstance
        public var share: Double
    }

    public var parts: [Part]
    public var basis: Basis

    public init(_ parts: [(ChemSubstance, Double)], basis: Basis) {
        self.parts = parts.map { Part(substance: $0.0, share: $0.1) }
        self.basis = basis
    }

    /// The share of each part by mass, in the order of the parts. By volume, liquids weigh their liquid volume and gases their moles;
    /// a mixture of both by volume is refused.
    public func massFractions() throws(ChemError) -> [Double] {
        guard !parts.isEmpty, parts.allSatisfy({ $0.share >= 0 && $0.share.isFinite }), parts.contains(where: { $0.share > 0 }) else {
            throw ChemError.badShares
        }
        let weights: [Double]
        switch basis {
        case .mass:
            weights = parts.map(\.share)
        case .mole:
            weights = parts.map { $0.share * $0.substance.molarMass }
        case .volume:
            let liquids = parts.compactMap(\.substance.liquid)
            if liquids.count == parts.count {
                weights = zip(parts, liquids).map { $0.share * $1.density }
            } else if liquids.isEmpty {
                weights = parts.map { $0.share * $0.substance.molarMass }
            } else {
                throw ChemError.mixedStates
            }
        }
        let total = weights.reduce(0, +)
        return weights.map { $0 / total }
    }

    /// Moles of each element in a kilogram of the mixture.
    public func atomsPerKilogram() throws(ChemError) -> [ChemElement: Double] {
        var atoms: [ChemElement: Double] = [:]
        for (part, fraction) in zip(parts, try massFractions()) {
            for (element, count) in part.substance.formula {
                atoms[element, default: 0] += fraction / part.substance.molarMass * count
            }
        }
        return atoms
    }
}

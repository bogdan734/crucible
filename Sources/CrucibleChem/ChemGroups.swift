/// A structure cut into Joback's groups: each atom that is not hydrogen in exactly one of them.
public struct ChemGroups: Equatable, Sendable {
    public var counts: [ChemGroup: Int]
    /// The bonds outside the groups' thermochemistry, as "N-N": between two atoms that are not carbon, and a nitrogen on a carbonyl
    /// carbon ("N-C=O"). With any of them no heat of formation is estimated.
    public var uncovered: [String]
    /// Whether the heat of formation is of the wide class, where the groups miss by tens of kJ/mol: a ring atom that is not aromatic,
    /// two rings sharing an atom, fewer than three carbons, or a carbon carrying two groups with atoms that are not carbon.
    public var wide: Bool

    /// The sum of a column of the table over the groups, added in the table's order so that the same molecule gives the same last
    /// digit every time; nil when a group has no number in it.
    public func sum(_ column: ChemGroup.Column) -> Double? {
        var total = 0.0
        for group in ChemGroup.allCases {
            guard let count = counts[group] else { continue }
            guard let value = group.value(column) else { return nil }
            total += Double(count) * value
        }
        return total
    }

    /// The groups, in the table's order, that have no number in one of `columns`.
    public func lacking(_ columns: [ChemGroup.Column]) -> [ChemGroup] {
        ChemGroup.allCases.filter { group in counts[group] != nil && columns.contains { group.value($0) == nil } }
    }

    public init(_ structure: ChemStructure) throws(ChemStructure.Problem) {
        typealias Problem = ChemStructure.Problem
        let atoms = structure.atoms
        guard atoms.contains(where: { $0.element == .C }) else { throw Problem("the group method is for compounds of carbon") }
        var counts: [ChemGroup: Int] = [:]
        /// The group each atom went to, and the first atom of that group, which tells two groups of one name apart.
        var (group, first) = ([ChemGroup?](repeating: nil, count: atoms.count), [Int?](repeating: nil, count: atoms.count))

        func take(_ name: ChemGroup, _ members: Int...) {
            for member in members { (group[member], first[member]) = (name, members[0]) }
            counts[name, default: 0] += 1
        }
        /// The neighbours of `atom` of `element`, bonded by `bond`, that no group has taken.
        func free(_ atom: Int, _ element: ChemElement, _ bond: ChemStructure.Bond) -> [Int] {
            atoms[atom].links.filter { atoms[$0.atom].element == element && $0.bond == bond && group[$0.atom] == nil }.map(\.atom)
        }
        func heavy(_ atom: Int) -> Int { atoms[atom].links.count }
        /// The oxygens double-bonded to `atom`: each has nothing else on it.
        func doubledOxygens(_ atom: Int) -> [Int] { free(atom, .O, .double) }

        for (index, atom) in atoms.enumerated() where atom.element == .N {
            let oxygens = doubledOxygens(index)
            if oxygens.count == 2 { take(.nitro, index, oxygens[0], oxygens[1]) }
        }
        for (index, atom) in atoms.enumerated() where atom.element == .C {
            // A carbon triple-bonded to a nitrogen at the end of the molecule.
            guard let nitrogen = free(index, .N, .triple).first(where: { heavy($0) == 1 }) else { continue }
            guard heavy(index) == 2, atom.hydrogens == 0 else { throw Problem("hydrogen cyanide has no group") }
            take(.nitrile, index, nitrogen)
        }
        for (index, atom) in atoms.enumerated() where atom.element == .C && group[index] == nil && atom.hydrogens == 0 {
            guard let doubled = doubledOxygens(index).first else { continue }
            let single = free(index, .O, .single)
            if let hydroxyl = single.first(where: { heavy($0) == 1 }) {
                take(.acid, index, doubled, hydroxyl)
            } else if let bridge = single.first(where: { !atoms[$0].ring }) {
                take(.ester, index, doubled, bridge)
            }
        }
        for (index, atom) in atoms.enumerated() where atom.element == .C && group[index] == nil {
            let doubled = doubledOxygens(index)
            guard doubled.count <= 1 else { throw Problem("carbon dioxide and its like have no group") }
            guard let oxygen = doubled.first else { continue }
            guard free(index, .O, .single).isEmpty else { throw Problem("formic acid, formates and ring esters have no group") }
            if atom.hydrogens == 1 {
                take(.aldehyde, index, oxygen)
            } else if atom.hydrogens == 0 {
                take(atom.ring ? .ringKetone : .ketone, index, oxygen)
            } else {
                throw Problem("formaldehyde has no group")
            }
        }
        for (index, atom) in atoms.enumerated() where atom.element == .O && group[index] == nil {
            if atom.links.contains(where: { $0.bond == .double }) {
                take(.otherOxygen, index)
            } else if atom.hydrogens == 1, heavy(index) == 1 {
                let other = atoms[atom.links[0].atom]
                take(other.aromatic ? .phenol : .alcohol, index)
            } else if atom.hydrogens == 0, heavy(index) == 2 {
                take(atom.ring ? .ringEther : .ether, index)
            } else {
                throw Problem("an oxygen here fits no group (water is in the table)")
            }
        }
        for (index, atom) in atoms.enumerated() where atom.element == .N && group[index] == nil {
            let bonds = atom.links.map(\.bond)
            if atom.aromatic {
                guard atom.hydrogens > 0 || heavy(index) == 2 else { throw Problem("a nitrogen with three bonds in a ring has no group") }
                take(atom.hydrogens > 0 ? .ringSecondaryAmine : .ringImine, index)
            } else if bonds.contains(.triple) {
                throw Problem("a triple bond to nitrogen outside a nitrile has no group")
            } else if bonds.contains(.double) {
                if atom.hydrogens == 1, heavy(index) == 1 {
                    take(.imino, index)
                } else if atom.hydrogens == 0, heavy(index) == 2 {
                    take(atom.ring ? .ringImine : .imine, index)
                } else {
                    throw Problem("a nitrogen with a double bond here fits no group")
                }
            } else if atom.hydrogens == 2, heavy(index) == 1 {
                take(.primaryAmine, index)
            } else if atom.hydrogens == 1, heavy(index) == 2 {
                take(atom.ring ? .ringSecondaryAmine : .secondaryAmine, index)
            } else if atom.hydrogens == 0, heavy(index) == 3 {
                guard !atom.ring else { throw Problem("a nitrogen with three bonds in a ring has no group") }
                take(.tertiaryAmine, index)
            } else {
                throw Problem("a nitrogen here fits no group (ammonia is in the table)")
            }
        }
        for (index, atom) in atoms.enumerated() where atom.element == .Cl { take(.chlorine, index) }
        for (index, atom) in atoms.enumerated() where atom.element == .C && group[index] == nil {
            let (bonds, hydrogens) = (atom.links.map(\.bond), atom.hydrogens)
            let fitting: [ChemGroup]
            if atom.aromatic {
                fitting = [.ringDoubleC, .ringDoubleCH]
            } else if bonds.contains(.triple) {
                guard !atom.ring else { throw Problem("a triple bond in a ring has no group") }
                fitting = [.tripleC, .tripleCH]
            } else if bonds.filter({ $0 == .double }).count == 2 {
                guard !atom.ring else { throw Problem("a carbon with two double bonds in a ring has no group") }
                fitting = [.allene]
            } else if bonds.contains(.double) {
                fitting = atom.ring ? [.ringDoubleC, .ringDoubleCH] : [.chainDoubleC, .chainDoubleCH, .chainDoubleCH2]
            } else {
                fitting = atom.ring ? [.ringC, .ringCH, .ringCH2] : [.chainC, .chainCH, .chainCH2, .chainCH3]
            }
            guard hydrogens < fitting.count else { throw Problem("a carbon here fits no group (methane is in the table)") }
            take(fitting[hydrogens], index)
        }

        var uncovered: [String] = []
        let carbonyls: Set<ChemGroup> = [.acid, .ester, .aldehyde, .ketone, .ringKetone]
        for (index, atom) in atoms.enumerated() {
            for link in atom.links where index < link.atom && atom.element != .C && atoms[link.atom].element != .C && first[index] != first[link.atom] {
                uncovered.append("\(atom.element.rawValue)-\(atoms[link.atom].element.rawValue)")
            }
            if atom.element == .C, let own = group[index], carbonyls.contains(own), atom.links.contains(where: { atoms[$0.atom].element == .N }) {
                uncovered.append("N-C=O")
            }
        }
        /// The groups with atoms that are not carbon which a carbon carries: its own, if it holds such an atom, and its neighbours'.
        func heteroGroups(_ index: Int) -> Set<Int> {
            Set(atoms[index].links.filter { atoms[$0.atom].element != .C }.compactMap { first[$0.atom] })
        }
        let saturated = atoms.contains { $0.ring && !$0.aromatic }
        let fused = atoms.contains { $0.links.filter(\.ring).count >= 3 }
        let crowded = atoms.indices.contains { atoms[$0].element == .C && heteroGroups($0).count >= 2 }
        let carbons = atoms.filter { $0.element == .C }.count
        (self.counts, self.uncovered, self.wide) = (counts, uncovered, saturated || fused || crowded || carbons < 3)
    }
}

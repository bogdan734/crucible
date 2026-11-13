extension ChemStructure {
    /// The most atoms, hydrogens aside, a structure may have.
    static let largest = 200

    /// How many bonds an atom of each element holds; nitrogen five where three are already taken.
    private static let valences: [ChemElement: [Int]] = [.C: [4], .N: [3, 5], .O: [2], .Cl: [1]]

    /// An atom while the text is read: its hydrogens are known only if a bracket said them, its bonds have no ring flags yet.
    private struct Draft {
        var element: ChemElement
        var aromatic: Bool
        var hydrogens: Int?
        var charge = 0
        var links: [(atom: Int, bond: Bond)] = []
    }

    /// Reads a SMILES string of C, H, O, N and Cl: atoms and aromatic atoms, bracket atoms with their hydrogens, bonds, branches and
    /// ring closures. Chirality and the sides of double bonds are read and dropped; isotopes, charges (a nitro group's aside) and
    /// several molecules in one string are refused.
    public init(smiles: String) throws(Problem) {
        let text = Array(smiles)
        var drafts: [Draft] = []
        var (branches, previous, pending): ([Int?], Int?, Bond??) = ([], nil, nil)
        var open: [String: (atom: Int, bond: Bond?)] = [:]

        func join(_ a: Int, _ b: Int, _ bond: Bond?) throws(Problem) {
            guard a != b, !drafts[a].links.contains(where: { $0.atom == b }) else { throw Problem("two atoms are bonded twice, or one to itself") }
            let made = bond ?? (drafts[a].aromatic && drafts[b].aromatic ? .aromatic : .single)
            drafts[a].links.append((b, made))
            drafts[b].links.append((a, made))
        }

        func add(_ draft: Draft) throws(Problem) {
            guard drafts.count < Self.largest else {
                throw Problem("more than \(Self.largest) atoms: a group method has nothing to say of a molecule that large")
            }
            drafts.append(draft)
            if let previous { try join(previous, drafts.count - 1, pending ?? nil) }
            (previous, pending) = (drafts.count - 1, nil)
        }

        var index = 0
        while index < text.count {
            let character = text[index]
            switch character {
            case "[":
                guard let end = text[index...].firstIndex(of: "]") else { throw Problem("a bracket is left open") }
                try add(try Self.bracket(String(text[(index + 1)..<end])))
                index = end + 1
            case "C" where index + 1 < text.count && text[index + 1] == "l":
                try add(Draft(element: .Cl, aromatic: false))
                index += 2
            case "C", "N", "O", "c", "n", "o":
                let element: ChemElement = character == "C" || character == "c" ? .C : character == "N" || character == "n" ? .N : .O
                try add(Draft(element: element, aromatic: character.isLowercase))
                index += 1
            case "-", "=", "#", ":", "/", "\\":
                pending = .some(character == "-" ? .single : character == "=" ? .double : character == "#" ? .triple : character == ":" ? .aromatic : nil)
                index += 1
            case "(":
                branches.append(previous)
                index += 1
            case ")":
                guard let back = branches.popLast() else { throw Problem("a branch closes that was never opened") }
                previous = back
                index += 1
            case _ where character == "%" || character.isNumber:
                let label: String
                if character == "%" {
                    label = String(text[min(index + 1, text.count)..<min(index + 3, text.count)])
                    index += 3
                } else {
                    label = String(character)
                    index += 1
                }
                guard let previous else { throw Problem("a ring number comes before any atom") }
                if let other = open.removeValue(forKey: label) {
                    try join(other.atom, previous, (pending ?? nil) ?? other.bond)
                } else {
                    open[label] = (previous, pending ?? nil)
                }
                pending = nil
            case ".":
                throw Problem("a dot joins separate molecules: make a mixture of them instead")
            default:
                throw Problem("'\(character)' is not read: the elements are C, H, O, N and Cl")
            }
        }
        guard open.isEmpty, branches.isEmpty else { throw Problem("a ring or a branch is left open") }
        if case .some(.some) = pending { throw Problem("a bond at the end leads nowhere") }
        guard !drafts.isEmpty else { throw Problem("no atoms") }

        // A nitro group written with charges, [N+](=O)[O-], becomes N(=O)=O.
        for nitrogen in drafts.indices where drafts[nitrogen].element == .N && drafts[nitrogen].charge == 1 {
            let oxide = drafts[nitrogen].links.firstIndex { drafts[$0.atom].element == .O && drafts[$0.atom].charge == -1 && $0.bond == .single }
            guard let oxide else { continue }
            let oxygen = drafts[nitrogen].links[oxide].atom
            guard let back = drafts[oxygen].links.firstIndex(where: { $0.atom == nitrogen }) else { continue }
            drafts[nitrogen].links[oxide].bond = .double
            drafts[oxygen].links[back].bond = .double
            (drafts[nitrogen].charge, drafts[oxygen].charge) = (0, 0)
        }
        guard drafts.allSatisfy({ $0.charge == 0 }) else { throw Problem("charged atoms are not read, except a nitro group written [N+](=O)[O-]") }

        var atoms: [Atom] = []
        for draft in drafts {
            let taken = draft.links.reduce(0) { $0 + ($1.bond == .double ? 2 : $1.bond == .triple ? 3 : 1) }
            let holds = Self.valences[draft.element] ?? []
            let hydrogens: Int
            if let said = draft.hydrogens {
                // A bracket said them: with its bonds they must fill the atom, an aromatic one but for one.
                guard (draft.aromatic ? holds.prefix(1).flatMap { [$0 - 1, $0] } : holds).contains(taken + said) else {
                    throw Problem("an atom in brackets has bonds missing or to spare: radicals and ions are not read")
                }
                hydrogens = said
            } else if draft.aromatic {
                let most = holds.first ?? 0
                guard taken <= most, draft.links.count <= (draft.element == .C ? 3 : most) else { throw Problem("\(draft.element.rawValue) has more bonds than it can hold") }
                hydrogens = max(0, most - taken - 1)
            } else {
                guard let fits = holds.first(where: { $0 >= taken }) else { throw Problem("\(draft.element.rawValue) has more bonds than it can hold") }
                hydrogens = fits - taken
            }
            atoms.append(Atom(element: draft.element, aromatic: draft.aromatic, hydrogens: hydrogens, links: draft.links.map { Link(atom: $0.atom, bond: $0.bond, ring: false) }))
        }
        self.atoms = atoms
        try closeRings()
    }

    /// The atom a bracket holds, `body` the text between the brackets: an element, chirality marks, hydrogens, a charge.
    private static func bracket(_ body: String) throws(Problem) -> Draft {
        let text = Array(body)
        if let first = text.first, first.isNumber { throw Problem("isotopes are not read") }
        let symbol = body.hasPrefix("Cl") ? "Cl" : String(text.prefix(1))
        let aromatic = symbol.first?.isLowercase ?? false
        guard let element = ChemElement(rawValue: aromatic ? symbol.uppercased() : symbol), valences[element] != nil else {
            throw Problem("[\(body)] is not read: the elements are C, H, O, N and Cl, and a hydrogen is written on its atom, as [nH]")
        }
        var draft = Draft(element: element, aromatic: aromatic, hydrogens: 0)
        var index = symbol.count
        while index < text.count, text[index] == "@" { index += 1 }
        if index < text.count, text[index] == "H" {
            (draft.hydrogens, index) = (1, index + 1)
            if index < text.count, let count = text[index].wholeNumberValue { (draft.hydrogens, index) = (count, index + 1) }
        }
        while index < text.count, text[index] == "+" || text[index] == "-" {
            draft.charge += text[index] == "+" ? 1 : -1
            index += 1
        }
        guard index == text.count else { throw Problem("[\(body)] is not read") }
        return draft
    }
}

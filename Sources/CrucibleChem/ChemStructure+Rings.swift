extension ChemStructure {
    /// The atoms reached from `start` without crossing the bond between `a` and `b`.
    private func reached(from start: Int, without a: Int, _ b: Int) -> Set<Int> {
        var (seen, queue): (Set<Int>, [Int]) = ([start], [start])
        while let atom = queue.popLast() {
            for link in atoms[atom].links where !((atom == a && link.atom == b) || (atom == b && link.atom == a)) && seen.insert(link.atom).inserted {
                queue.append(link.atom)
            }
        }
        return seen
    }

    /// Marks the bonds that close rings, refuses a structure in pieces, and marks as aromatic the rings written with single and double
    /// bonds.
    mutating func closeRings() throws(Problem) {
        guard reached(from: 0, without: -1, -1).count == atoms.count else { throw Problem("the structure is in separate pieces") }
        for a in atoms.indices {
            for place in atoms[a].links.indices {
                let b = atoms[a].links[place].atom
                // Still joined without the bond: it closes a ring.
                if a < b, reached(from: a, without: a, b).contains(b), let back = atoms[b].links.firstIndex(where: { $0.atom == a }) {
                    atoms[a].links[place].ring = true
                    atoms[b].links[back].ring = true
                }
            }
        }
        for atom in aromaticByBonds() { atoms[atom].aromatic = true }
    }

    /// The atoms of rings that are aromatic by their bonds: a ring of six whose every atom has a double bond in a ring (or is written
    /// aromatic), and a ring of five with four such atoms and one oxygen or nitrogen to give its pair.
    private func aromaticByBonds() -> Set<Int> {
        func joined(_ atom: Int) -> Bool { atoms[atom].aromatic || atoms[atom].links.contains { $0.bond == .double && $0.ring } }
        func gives(_ atom: Int) -> Bool { atoms[atom].element == .O || atoms[atom].element == .N }
        var found: Set<Int> = []
        func walk(_ path: [Int]) {
            guard let last = path.last else { return }
            for link in atoms[last].links {
                if link.atom == path[0], path.count == 5 || path.count == 6 {
                    let lone = path.filter { !joined($0) }
                    if (path.count == 6 && lone.isEmpty) || (path.count == 5 && lone.count == 1 && gives(lone[0])) { found.formUnion(path) }
                } else if !path.contains(link.atom), path.count < 6 {
                    walk(path + [link.atom])
                }
            }
        }
        for start in atoms.indices where atoms[start].ring { walk([start]) }
        return found
    }
}

/// A molecule as a group method reads it: its atoms that are not hydrogen, each with the hydrogens on it, its bonds, and whether it
/// sits in a ring.
public struct ChemStructure: Equatable, Sendable {
    public enum Bond: Equatable, Sendable { case single, double, triple, aromatic }

    /// A bond from an atom to the atom at `atom` in the structure's list; `ring` when cutting it leaves the molecule in one piece.
    public struct Link: Equatable, Sendable {
        public var atom: Int
        public var bond: Bond
        public var ring: Bool

        public init(atom: Int, bond: Bond, ring: Bool) {
            self.atom = atom
            self.bond = bond
            self.ring = ring
        }
    }

    public struct Atom: Equatable, Sendable {
        public var element: ChemElement
        /// Written aromatic, or in a ring of single and double bonds that is one.
        public var aromatic: Bool
        public var hydrogens: Int
        public var links: [Link]

        /// Whether a bond of it closes a ring.
        public var ring: Bool { links.contains(where: \.ring) }
    }

    /// Why a structure is not read, or fits no group, said so that it can be shown as it is.
    public struct Problem: Error, Equatable, Sendable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public var atoms: [Atom]

    /// Atoms of each element in the molecule, hydrogens with them.
    public var formula: [ChemElement: Double] {
        var counts: [ChemElement: Double] = [:]
        for atom in atoms {
            counts[atom.element, default: 0] += 1
            if atom.hydrogens > 0 { counts[.H, default: 0] += Double(atom.hydrogens) }
        }
        return counts
    }
}

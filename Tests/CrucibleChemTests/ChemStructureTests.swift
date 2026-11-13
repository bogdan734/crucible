import Foundation
import Testing

@testable import CrucibleChem

/// A molecule read from its SMILES: atoms, bonds, hydrogens and rings, against hand counts and against the prototype's file.
@Suite struct ChemStructureTests {
    /// What the prototype made of each structure (`Validation/refs/chem_estimates.json`).
    static func reference() throws -> [String: [String: Any]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/chem_estimates.json")
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(file["estimates"] as? [String: [String: Any]])
    }

    private func hydrogens(_ smiles: String) throws -> [Int] { try ChemStructure(smiles: smiles).atoms.map(\.hydrogens) }

    @Test func everyStructureOfTheFileReadsToItsFormulaOrItsRefusal() throws {
        // 162 structures: those the prototype's reader refused are refused here in the same words, the others have its atoms.
        let reference = try Self.reference()
        #expect(reference.count == 162)
        for (smiles, expected) in reference {
            if expected["stage"] as? String == "structure" {
                let reason = try #require(expected["refused"] as? String)
                #expect(throws: ChemStructure.Problem(reason), "\(smiles.prefix(20))") { try ChemStructure(smiles: smiles) }
            } else {
                let counts = try #require(expected["formula"] as? [String: Double], "\(smiles)")
                let formula = try ChemStructure(smiles: smiles).formula
                #expect(Dictionary(uniqueKeysWithValues: formula.map { ($0.key.rawValue, $0.value) }) == counts, "\(smiles)")
            }
        }
    }

    @Test func chainsBranchesAndRingsAreRead() throws {
        // Isooctane, CC(C)CC(C)(C)C: eight carbons, hydrogens 3 1 3 2 0 3 3 3, and the second carbon bonded to the first, third and fourth.
        let isooctane = try ChemStructure(smiles: "CC(C)CC(C)(C)C")
        #expect(isooctane.atoms.map(\.hydrogens) == [3, 1, 3, 2, 0, 3, 3, 3] && isooctane.atoms.allSatisfy { $0.element == .C && !$0.ring })
        #expect(isooctane.atoms[1].links.map(\.atom) == [0, 2, 3] && isooctane.atoms[4].links.map(\.atom) == [3, 5, 6, 7])
        #expect(isooctane.formula == [.C: 8, .H: 18])
        // Cyclohexane closes its ring by a number, and by a two-digit one after %.
        for smiles in ["C1CCCCC1", "C%12CCCCC%12"] {
            let ring = try ChemStructure(smiles: smiles)
            #expect(ring.atoms.count == 6 && ring.atoms.allSatisfy { $0.ring && $0.hydrogens == 2 && $0.links.count == 2 })
            #expect(ring.atoms[0].links.map(\.atom) == [1, 5])
        }
        // Chirality marks and the slashes of a double bond's sides are read and dropped.
        #expect(try ChemStructure(smiles: "C[C@H](O)CC") == ChemStructure(smiles: "CC(O)CC"))
        #expect(try ChemStructure(smiles: "CC/C=C\\CC") == ChemStructure(smiles: "CCC=CCC"))
        // A bond sign before a ring number is the ring bond's, at either end, and is spent there.
        #expect(try hydrogens("C=1CCCCC1") == [1, 2, 2, 2, 2, 1] && hydrogens("C1CCCCC=1") == [1, 2, 2, 2, 2, 1] && hydrogens("C1=CCCCC1") == [1, 1, 2, 2, 2, 2])
    }

    @Test func hydrogensFillTheValence() throws {
        // Carbon 4, nitrogen 3 (5 where its bonds already need it), oxygen 2, chlorine 1; a bracket atom has what it says.
        #expect(try hydrogens("C=C") == [2, 2] && hydrogens("C#C") == [1, 1] && hydrogens("CO") == [3, 1] && hydrogens("CN") == [3, 2])
        #expect(try hydrogens("CC#N") == [3, 0, 0] && hydrogens("CN(=O)=O") == [3, 0, 0, 0] && hydrogens("ClCCl") == [0, 2, 0])
        #expect(try hydrogens("[CH3][CH2][OH]") == [3, 2, 1] && hydrogens("C[NH]C") == [3, 1, 3] && hydrogens("[CH2]=[CH2]") == [2, 2])
        #expect(try ChemStructure(smiles: "C[Cl]") == ChemStructure(smiles: "CCl") && hydrogens("[cH]1[cH][cH][cH][cH][cH]1") == [1, 1, 1, 1, 1, 1])
        // An atom in brackets whose bonds and hydrogens do not fill it is a radical: refused.
        for smiles in ["C[C]C", "C[O]", "C[CH]C", "[CH3]", "C[N+](=O)[O-]C"] {
            #expect(throws: ChemStructure.Problem("an atom in brackets has bonds missing or to spare: radicals and ions are not read"), "\(smiles)") { try ChemStructure(smiles: smiles) }
        }
        let ethene = try ChemStructure(smiles: "C=C"), nitrile = try ChemStructure(smiles: "CC#N")
        #expect(ethene.atoms[0].links == [.init(atom: 1, bond: .double, ring: false)] && nitrile.atoms[2].links == [.init(atom: 1, bond: .triple, ring: false)])
    }

    @Test func anAromaticAtomKeepsOneValenceForItsRing() throws {
        // Benzene's carbons have one hydrogen each, toluene's ring carbon under the methyl none; pyridine's nitrogen and furan's oxygen none,
        // pyrrole's nitrogen the one written on it. Bonds between aromatic atoms are aromatic, a written dash between them is single.
        #expect(try hydrogens("c1ccccc1") == [1, 1, 1, 1, 1, 1] && hydrogens("Cc1ccccc1") == [3, 0, 1, 1, 1, 1, 1])
        #expect(try hydrogens("c1ccncc1") == [1, 1, 1, 0, 1, 1] && hydrogens("c1ccoc1") == [1, 1, 1, 0, 1] && hydrogens("c1cc[nH]c1") == [1, 1, 1, 1, 1])
        let benzene = try ChemStructure(smiles: "c1ccccc1"), biphenyl = try ChemStructure(smiles: "c1ccccc1-c1ccccc1")
        #expect(benzene.atoms.allSatisfy { $0.aromatic && $0.links.allSatisfy { $0.bond == .aromatic && $0.ring } })
        let between = try #require(biphenyl.atoms[5].links.first { $0.atom == 6 })
        #expect(between.bond == .single && !between.ring && biphenyl.atoms.allSatisfy { $0.ring && $0.aromatic })
        // A bond from an aromatic atom to one that is not is single.
        #expect(try ChemStructure(smiles: "Cc1ccccc1").atoms[0].links == [.init(atom: 1, bond: .single, ring: false)])
    }

    @Test func aNitroGroupReadsBothWays() throws {
        // Written with charges, [N+](=O)[O-], it is N(=O)=O; no other charge is read.
        #expect(try ChemStructure(smiles: "C[N+](=O)[O-]") == ChemStructure(smiles: "CN(=O)=O"))
        #expect(throws: ChemStructure.Problem("charged atoms are not read, except a nitro group written [N+](=O)[O-]")) { try ChemStructure(smiles: "C[O-]") }
        #expect(throws: ChemStructure.Problem("charged atoms are not read, except a nitro group written [N+](=O)[O-]")) { try ChemStructure(smiles: "C[N+](C)(C)C") }
        // An oxygen must carry the other charge: [N+](=O)O and [N+](=O)[NH-] are no nitro groups.
        for smiles in ["C[N+](=O)O", "C[N+](=O)[NH-]"] {
            #expect(throws: ChemStructure.Problem("charged atoms are not read, except a nitro group written [N+](=O)[O-]"), "\(smiles)") { try ChemStructure(smiles: smiles) }
        }
    }

    @Test func aRingBondIsOneWhoseCuttingLeavesOnePiece() throws {
        // Methylcyclohexane: the methyl and its bond are outside the ring, the six and their bonds in it.
        let molecule = try ChemStructure(smiles: "CC1CCCCC1")
        #expect(molecule.atoms.map(\.ring) == [false, true, true, true, true, true, true])
        #expect(molecule.atoms[1].links.map(\.ring) == [false, true, true] && molecule.atoms[0].links.map(\.ring) == [false])
        // Decalin's two shared carbons close three ring bonds each.
        let decalin = try ChemStructure(smiles: "C1CCC2CCCCC2C1")
        #expect(decalin.atoms.map { $0.links.filter(\.ring).count } == [2, 2, 2, 3, 2, 2, 2, 2, 3, 2])
    }

    @Test func aRingOfSinglesAndDoublesIsTheAromaticRing() throws {
        // Benzene, pyridine, furan, pyrrole and naphthalene written with double bonds are aromatic as in their lower-case spelling;
        // cyclohexadiene, cyclopentadiene and quinone are not.
        for smiles in ["C1=CC=CC=C1", "N1=CC=CC=C1", "O1C=CC=C1", "N1C=CC=C1", "C1=CC=C2C=CC=CC2=C1"] {
            #expect(try ChemStructure(smiles: smiles).atoms.allSatisfy(\.aromatic), "\(smiles)")
        }
        for smiles in ["C1=CC=CCC1", "C1=CC=CC1", "O=C1C=CC(=O)C=C1", "C1CCCCC1", "C=CC=C"] {
            #expect(try ChemStructure(smiles: smiles).atoms.allSatisfy { !$0.aromatic }, "\(smiles)")
        }
        // 1H-phenalene's CH2 sits in a ring of six with five atoms that have ring double bonds: one short, not aromatic.
        #expect(try ChemStructure(smiles: "C1C=CC2=CC=CC3=CC=CC1=C23").atoms.map(\.aromatic) == [false, false, false] + Array(repeating: true, count: 10))
        // Toluene's methyl is not aromatic in either spelling, and the hydrogens are the same.
        let (written, lower) = (try ChemStructure(smiles: "CC1=CC=CC=C1"), try ChemStructure(smiles: "Cc1ccccc1"))
        #expect(written.atoms.map(\.aromatic) == lower.atoms.map(\.aromatic) && written.atoms.map(\.hydrogens) == lower.atoms.map(\.hydrogens))
    }

    @Test func whatIsWrittenWrongIsRefusedWithItsReason() {
        let cases: [(String, String)] = [
            ("", "no atoms"), ("C(", "a ring or a branch is left open"), ("C1CC", "a ring or a branch is left open"), ("C)", "a branch closes that was never opened"),
            ("1CC1", "a ring number comes before any atom"), ("C=", "a bond at the end leads nowhere"), ("C11", "two atoms are bonded twice, or one to itself"),
            ("C1C1", "two atoms are bonded twice, or one to itself"), ("(C)C", "the structure is in separate pieces"), ("[", "a bracket is left open"),
            ("[13CH4]", "isotopes are not read"), ("[CH3:1]", "[CH3:1] is not read"), ("CC.CC", "a dot joins separate molecules: make a mixture of them instead"),
            ("CS", "'S' is not read: the elements are C, H, O, N and Cl"), ("C(C)(C)(C)(C)C", "C has more bonds than it can hold"),
            ("c1ccccc1(C)C", "C has more bonds than it can hold"), ("c1ccn(=O)(=O)c1", "N has more bonds than it can hold"), ("c1cco(C)c1", "O has more bonds than it can hold"),
            ("c1ccn(=O)cc1", "N has more bonds than it can hold"), ("c1ccc(#C)cc1", "C has more bonds than it can hold"),
            ("[H]C", "[H] is not read: the elements are C, H, O, N and Cl, and a hydrogen is written on its atom, as [nH]"),
            ("[Si]", "[Si] is not read: the elements are C, H, O, N and Cl, and a hydrogen is written on its atom, as [nH]"),
            (String(repeating: "C", count: 201), "more than 200 atoms: a group method has nothing to say of a molecule that large"),
        ]
        for (smiles, reason) in cases {
            #expect(throws: ChemStructure.Problem(reason), "\(smiles.prefix(20))") { try ChemStructure(smiles: smiles) }
        }
        // Two hundred atoms are read.
        #expect((try? ChemStructure(smiles: String(repeating: "C", count: 200)))?.atoms.count == 200)
    }
}

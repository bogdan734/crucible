import Foundation
import Testing

@testable import CrucibleChem

/// Joback's table as fetched, and structures cut into its groups: by hand, and as the prototype cut them.
@Suite struct ChemGroupsTests {
    private func groups(_ smiles: String) throws -> ChemGroups { try ChemGroups(try ChemStructure(smiles: smiles)) }

    /// The atoms each group holds, to add them up against the molecule's.
    private static let atoms: [ChemGroup: [ChemElement: Double]] = [
        .chainCH3: [.C: 1, .H: 3], .chainCH2: [.C: 1, .H: 2], .chainCH: [.C: 1, .H: 1], .chainC: [.C: 1], .chainDoubleCH2: [.C: 1, .H: 2], .chainDoubleCH: [.C: 1, .H: 1],
        .chainDoubleC: [.C: 1], .allene: [.C: 1], .tripleCH: [.C: 1, .H: 1], .tripleC: [.C: 1], .ringCH2: [.C: 1, .H: 2], .ringCH: [.C: 1, .H: 1], .ringC: [.C: 1],
        .ringDoubleCH: [.C: 1, .H: 1], .ringDoubleC: [.C: 1], .chlorine: [.Cl: 1], .alcohol: [.O: 1, .H: 1], .phenol: [.O: 1, .H: 1], .ether: [.O: 1], .ringEther: [.O: 1],
        .ketone: [.C: 1, .O: 1], .ringKetone: [.C: 1, .O: 1], .aldehyde: [.C: 1, .H: 1, .O: 1], .acid: [.C: 1, .O: 2, .H: 1], .ester: [.C: 1, .O: 2], .otherOxygen: [.O: 1],
        .primaryAmine: [.N: 1, .H: 2], .secondaryAmine: [.N: 1, .H: 1], .ringSecondaryAmine: [.N: 1, .H: 1], .tertiaryAmine: [.N: 1], .imine: [.N: 1], .ringImine: [.N: 1],
        .imino: [.N: 1, .H: 1], .nitrile: [.C: 1, .N: 1], .nitro: [.N: 1, .O: 2],
    ]

    @Test func theTableIsJobacksAsFetched() throws {
        // Every group's fifteen numbers are the fetched table's row of the same name; the rows left over are those of the elements the
        // reader does not read: 35 and 6 of the 41.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/joback_groups.json")
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let rows = try #require(file["groups"] as? [[String: Any]])
        var left = Set(rows.compactMap { $0["name"] as? String })
        #expect(rows.count == 41 && ChemGroup.allCases.count == 35)
        for group in ChemGroup.allCases {
            let row = try #require(rows.first { $0["name"] as? String == group.rawValue }, "\(group.rawValue)")
            let values = try #require(row["values"] as? [Any])
            #expect(values.map { ($0 as? NSNumber)?.doubleValue } == ChemGroup.Column.allCases.map { group.value($0) }, "\(group.rawValue)")
            left.remove(group.rawValue)
        }
        #expect(left == ["-F", "-Br", "-I", "-SH", "-S- (non-ring)", "-S- (ring)"])
    }

    @Test func acetoneAddsUpAsInTheWorkedExample() throws {
        // Wikipedia's example: two methyls and a ketone, with the sums it prints for every column.
        let acetone = try groups("CC(C)=O")
        #expect(acetone.counts == [.chainCH3: 2, .ketone: 1] && acetone.uncovered.isEmpty && !acetone.wide)
        let printed: [(ChemGroup.Column, Double)] = [
            (.criticalTemperature, 0.0662), (.criticalPressure, 7.0e-4), (.criticalVolume, 192), (.boiling, 123.91), (.melting, 51.0), (.formationEnthalpy, -286.12),
            (.formationGibbs, -208.42), (.heatA, 45.45), (.heatB, 5.084e-2), (.heatC, 2.703e-4), (.heatD, -1.9054e-7), (.fusionHeat, 6.005), (.evaporationHeat, 13.718),
            (.viscosityA, 1436.93), (.viscosityB, -3.788),
        ]
        for (column, sum) in printed {
            let ours = try #require(acetone.sum(column))
            #expect(abs(ours - sum) <= 1e-9 * max(1, abs(sum)), "\(column): \(ours) against \(sum)")
        }
    }

    @Test func everyStructureOfTheFileIsCutAsThePrototypeCutIt() throws {
        // Of the 138: those the prototype could not cut are refused here in its words; the others have its groups, its bonds outside
        // the groups' thermochemistry and its class, and their groups' atoms add up to the molecule's.
        for (smiles, expected) in try ChemStructureTests.reference() where expected["stage"] as? String != "structure" {
            let structure = try ChemStructure(smiles: smiles)
            if expected["stage"] as? String == "groups" {
                let reason = try #require(expected["refused"] as? String)
                #expect(throws: ChemStructure.Problem(reason), "\(smiles)") { try ChemGroups(structure) }
                continue
            }
            let cut = try ChemGroups(structure)
            var atoms: [ChemElement: Double] = [:]
            for (group, count) in cut.counts {
                for (element, held) in try #require(Self.atoms[group]) { atoms[element, default: 0] += Double(count) * held }
            }
            #expect(atoms == structure.formula, "\(smiles)")
            guard expected["stage"] == nil else { continue }
            let counts = try #require(expected["groups"] as? [String: Int], "\(smiles)")
            #expect(Dictionary(uniqueKeysWithValues: cut.counts.map { ($0.key.rawValue, $0.value) }) == counts, "\(smiles)")
            #expect(cut.uncovered == expected["uncovered"] as? [String] && cut.wide == expected["wide"] as? Bool, "\(smiles)")
        }
    }

    @Test func eachAtomGoesIntoOneGroup() throws {
        let cases: [(String, [ChemGroup: Int])] = [
            ("CCO", [.chainCH3: 1, .chainCH2: 1, .alcohol: 1]), ("CC(C)CC(C)(C)C", [.chainCH3: 5, .chainCH2: 1, .chainCH: 1, .chainC: 1]),
            ("Cc1ccccc1", [.chainCH3: 1, .ringDoubleC: 1, .ringDoubleCH: 5]), ("C1CCCCC1", [.ringCH2: 6]), ("CC1CCCCC1", [.chainCH3: 1, .ringCH: 1, .ringCH2: 5]),
            ("CC(O)=O", [.chainCH3: 1, .acid: 1]), ("CCOC(C)=O", [.chainCH3: 2, .chainCH2: 1, .ester: 1]), ("COC(=O)OC", [.chainCH3: 2, .ester: 1, .ether: 1]),
            ("CC=O", [.chainCH3: 1, .aldehyde: 1]), ("O=C1CCCCC1", [.ringCH2: 5, .ringKetone: 1]), ("C[N+](=O)[O-]", [.chainCH3: 1, .nitro: 1]),
            ("CC#N", [.chainCH3: 1, .nitrile: 1]), ("Oc1ccccc1", [.phenol: 1, .ringDoubleC: 1, .ringDoubleCH: 5]), ("OC1CCCCC1", [.alcohol: 1, .ringCH: 1, .ringCH2: 5]),
            ("C1CCOC1", [.ringCH2: 4, .ringEther: 1]), ("CCOCC", [.chainCH3: 2, .chainCH2: 2, .ether: 1]), ("c1ccncc1", [.ringImine: 1, .ringDoubleCH: 5]),
            ("c1cc[nH]c1", [.ringSecondaryAmine: 1, .ringDoubleCH: 4]), ("Nc1ccccc1", [.primaryAmine: 1, .ringDoubleC: 1, .ringDoubleCH: 5]),
            ("CCN(CC)CC", [.chainCH3: 3, .chainCH2: 3, .tertiaryAmine: 1]), ("CNC", [.chainCH3: 2, .secondaryAmine: 1]), ("C1CCNCC1", [.ringCH2: 5, .ringSecondaryAmine: 1]),
            ("Clc1ccccc1", [.chlorine: 1, .ringDoubleC: 1, .ringDoubleCH: 5]), ("C=C=C", [.chainDoubleCH2: 2, .allene: 1]), ("CC#C", [.chainCH3: 1, .tripleC: 1, .tripleCH: 1]),
            ("CC(C)=C", [.chainCH3: 2, .chainDoubleC: 1, .chainDoubleCH2: 1]), ("CC=CC", [.chainCH3: 2, .chainDoubleCH: 2]), ("C1=CCCCC1", [.ringDoubleCH: 2, .ringCH2: 4]),
            ("CC1=CCCCC1", [.chainCH3: 1, .ringDoubleC: 1, .ringDoubleCH: 1, .ringCH2: 4]), ("C1CCC1(C)C", [.ringCH2: 3, .ringC: 1, .chainCH3: 2]),
            ("CC(=O)OC(C)=O", [.chainCH3: 2, .ester: 1, .ketone: 1]), ("CC(C)=N", [.chainCH3: 2, .chainDoubleC: 1, .imino: 1]), ("CC=NC", [.chainCH3: 2, .chainDoubleCH: 1, .imine: 1]),
            ("CN=O", [.chainCH3: 1, .imine: 1, .otherOxygen: 1]),
        ]
        for (smiles, counts) in cases { #expect(try groups(smiles).counts == counts, "\(smiles)") }
    }

    @Test func whatFitsNoGroupIsRefusedWithItsReason() {
        let cases: [(String, String)] = [
            ("C", "a carbon here fits no group (methane is in the table)"), ("C=O", "formaldehyde has no group"), ("O=C=O", "carbon dioxide and its like have no group"),
            ("OC=O", "formic acid, formates and ring esters have no group"), ("COC=O", "formic acid, formates and ring esters have no group"),
            ("O=C1CCCO1", "formic acid, formates and ring esters have no group"), ("C#N", "hydrogen cyanide has no group"), ("N", "the group method is for compounds of carbon"),
            ("O", "the group method is for compounds of carbon"), ("ClCl", "the group method is for compounds of carbon"), ("OO", "the group method is for compounds of carbon"),
            ("C1CCN(C)C1", "a nitrogen with three bonds in a ring has no group"), ("Cn1cccc1", "a nitrogen with three bonds in a ring has no group"),
            ("C1CC#C1", "a triple bond in a ring has no group"), ("C1=C=CCCC1", "a carbon with two double bonds in a ring has no group"),
            ("C[N+]#[C-]", "charged atoms are not read, except a nitro group written [N+](=O)[O-]"), ("CN(C)(C)(C)C", "a nitrogen here fits no group (ammonia is in the table)"),
            ("CN#N", "a triple bond to nitrogen outside a nitrile has no group"), ("C=N(C)C", "a nitrogen with a double bond here fits no group"),
            ("CC#NC", "a triple bond to nitrogen outside a nitrile has no group"), ("CN(=O)C", "a nitrogen with a double bond here fits no group"),
        ]
        for (smiles, reason) in cases { #expect(throws: ChemStructure.Problem(reason), "\(smiles)") { try groups(smiles) } }
    }

    @Test func bondsOutsideTheGroupsThermochemistryAreNamed() throws {
        // Two atoms that are not carbon bonded outside one group, and a nitrogen on a carbonyl carbon; a nitro group's own bonds are inside.
        #expect(try groups("CNN").uncovered == ["N-N"] && groups("CC(C)(C)OOC(C)(C)C").uncovered == ["O-O"] && groups("CO[N+](=O)[O-]").uncovered == ["O-N"])
        #expect(try groups("CC(N)=O").uncovered == ["N-C=O"] && groups("CN(C)C=O").uncovered == ["N-C=O"] && groups("NC(N)=O").uncovered == ["N-C=O"])
        // A carbamate's ester carbon, a carbamic acid's and a lactam's ring carbonyl are amides' too.
        #expect(try groups("CNC(=O)OC").uncovered == ["N-C=O"] && groups("CNC(O)=O").uncovered == ["N-C=O"] && groups("O=C1CCCN1").uncovered == ["N-C=O"])
        #expect(try groups("C[N+](=O)[O-]").uncovered.isEmpty && groups("CCO").uncovered.isEmpty && groups("NCCO").uncovered.isEmpty)
    }

    @Test func theWideClassIsRingsThatAreNotAromaticSmallMoleculesAndCrowdedCarbons() throws {
        // Wide: a ring atom that is not aromatic, two rings sharing an atom, fewer than three carbons, a carbon with two groups of other atoms.
        for smiles in ["C1CCCCC1", "CC1CCCCC1", "C1CCOC1", "c1ccc2ccccc2c1", "CCO", "CO", "COC", "COCOC", "COC(=O)OC", "CC(=O)Cl", "CCC(Cl)Cl", "CC(=O)OC(C)=O", "C1=CCCCC1"] {
            #expect(try groups(smiles).wide, "\(smiles)")
        }
        for smiles in ["c1ccccc1", "C1=CC=CC=C1", "Cc1ccccc1", "c1ccccc1-c1ccccc1", "CCCO", "CCC", "CCOC(C)=O", "CC(C)=O", "ClCCCCl", "CCC(=O)O", "OCC(O)CO", "CCCN"] {
            #expect(try !groups(smiles).wide, "\(smiles)")
        }
    }

    @Test func aColumnAddsUpOrSaysWhichGroupLacksIt() throws {
        // Ethanol's boiling increments are 23.58 + 22.88 + 92.88; aniline's amine has no viscosity, so the sum is nil and the group is named.
        let (ethanol, aniline) = (try groups("CCO"), try groups("Nc1ccccc1"))
        #expect(abs(try #require(ethanol.sum(.boiling)) - 139.34) < 1e-9 && ethanol.lacking(ChemGroup.Column.allCases).isEmpty)
        #expect(aniline.sum(.viscosityA) == nil && aniline.sum(.boiling) != nil && aniline.lacking([.viscosityA, .boiling]) == [.primaryAmine])
        #expect(try groups("CC=NC").lacking([.criticalVolume]) == [.imine] && groups("CC=NC").lacking([.boiling]).isEmpty)
    }
}

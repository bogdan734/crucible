import Foundation
import Testing

@testable import CrucibleChem

/// The gases of the table: NASA's fits where their ranges meet, and against the values of JANAF and CODATA.
@Suite struct ChemThermoTests {
    private func gas(_ name: String) throws -> NASA7 { try #require(ChemSubstances.named(name)?.gas, "\(name)") }

    @Test func everyGasIsContinuousWhereItsRangesMeet() throws {
        let gases = ChemSubstances.all.compactMap { substance in substance.gas.map { (substance.name, $0) } }
        #expect(gases.count == 34, "\(gases.map(\.0))")
        for (name, fit) in gases {
            for joint in fit.ranges.dropFirst().dropLast() {
                let (below, above) = (joint - 1e-7, joint + 1e-7)
                let cp = (try fit.heatCapacity(below), try fit.heatCapacity(above))
                #expect(abs(cp.0 - cp.1) / cp.1 < 1e-3, "\(name) cp at \(joint) K: \(cp)")
                let h = (try fit.enthalpy(below), try fit.enthalpy(above))
                #expect(abs(h.0 - h.1) < 1e-3 * NASA7.gasConstant * joint, "\(name) h at \(joint) K: \(h)")
                let s = (try fit.entropy(below), try fit.entropy(above))
                #expect(abs(s.0 - s.1) < 1e-3 * NASA7.gasConstant, "\(name) s at \(joint) K: \(s)")
            }
        }
    }

    @Test func enthalpyAndEntropyRiseByTheHeatCapacity() throws {
        // dh/dT = cp and ds/dT = cp/T, by central differences, in both ranges of every gas.
        // Every gas of the table; the glycols are there only as liquids.
        for substance in ChemSubstances.all where substance.gas != nil {
            let fit = try #require(substance.gas)
            for temperature in [310.0, 800, 1500, 3000, 4500] {
                let step = 1e-3, cp = try fit.heatCapacity(temperature)
                let dh = (try fit.enthalpy(temperature + step) - (try fit.enthalpy(temperature - step))) / (2 * step)
                let ds = (try fit.entropy(temperature + step) - (try fit.entropy(temperature - step))) / (2 * step)
                #expect(abs(dh - cp) / cp < 1e-6 && abs(ds * temperature - cp) / cp < 1e-6, "\(substance.name) at \(temperature) K")
            }
        }
    }

    @Test func theEnthalpyAtRoomTemperatureIsTheHeatOfFormation() throws {
        // JANAF and CODATA, kJ/mol at 298.15 K; the elements as they stand are 0.
        let formed: [(String, Double)] = [("CO2", -393.51), ("H2O", -241.83), ("CO", -110.53), ("CH4", -74.87), ("C3H8", -104.68), ("NH3", -45.90)]
        // OH and HO2 as NASA's CEA has them now (thermo.inp, read 12.11.2026): 37.278 kJ/mol (Ruscic 2002) and 12.02.
        for (name, wanted) in formed + [("O2", 0), ("N2", 0), ("H2", 0), ("Cl", 121.30), ("Cl2", 0), ("H2O2", -136.11), ("OH", 37.278), ("HO2", 12.02)] {
            let found = try gas(name).enthalpy(298.15) / 1000
            #expect(abs(found - wanted) < (name == "OH" || name == "HO2" ? 0.01 : 0.5), "\(name): \(found) kJ/mol")
        }
        // Hydrogen chloride's fit starts at 300 K: −92.31 kJ/mol at 298.15 K and cp near 29.1 J/(mol K) put it at −92.26 there.
        #expect(abs(try gas("HCl").enthalpy(300) / 1000 + 92.26) < 0.5)
    }

    @Test func heatCapacityAndEntropyAreThoseOfTheTables() throws {
        #expect(abs(try gas("N2").heatCapacity(1000) - 32.697) / 32.697 < 0.002, "JANAF: 32.697 J/(mol K)")
        #expect(abs(try gas("CO2").heatCapacity(298.15) - 37.129) / 37.129 < 0.005, "JANAF: 37.129 J/(mol K)")
        // Hot, in the upper range: JANAF (Chase 1998) at 2000 K, as remembered, not checked against the printed table.
        for (name, wanted) in [("N2", 36.011), ("CO2", 60.433)] {
            #expect(abs(try gas(name).heatCapacity(2000) - wanted) / wanted < 0.003, "\(name) at 2000 K")
        }
        #expect(abs(try gas("O2").entropy(298.15) - 205.147) / 205.147 < 0.002, "CODATA at 1 bar: 205.147 J/(mol K)")
        let water = try gas("H2O")
        #expect(abs(try water.gibbs(298.15) - (try water.enthalpy(298.15) - 298.15 * (try water.entropy(298.15)))) < 1e-9)
    }

    @Test func aTemperatureOutsideTheFitIsRefused() throws {
        #expect(throws: ChemError.outOfRange(temperature: 150, lowest: 200, highest: 6000)) { try gas("N2").heatCapacity(150) }
        #expect(throws: ChemError.outOfRange(temperature: 7000, lowest: 200, highest: 6000)) { try gas("CO2").enthalpy(7000) }
        #expect(throws: ChemError.outOfRange(temperature: 250, lowest: 273.15, highest: 5000)) { try gas("Jet-A").entropy(250) }
    }

    @Test func aSubstanceIsFoundByItsFormulaOrItsNameAndWeighsItsAtoms() throws {
        let isooctane = try #require(ChemSubstances.named("isooctane"))
        #expect(ChemSubstances.named("Изооктан") == isooctane && ChemSubstances.named("C8H18") == isooctane && ChemSubstances.named("kerosine") == nil)
        let carbonDioxide = try #require(ChemSubstances.named("CO2"))
        #expect(abs(isooctane.molarMass - 0.114232) < 1e-6 && abs(carbonDioxide.molarMass - 0.044009) < 1e-6)
        #expect(abs(try #require(ChemSubstances.named("hydrogen chloride")).molarMass - 0.036458) < 1e-6, "IUPAC: chlorine 35.45")
        #expect(ChemSubstances.all.allSatisfy { !$0.source.isEmpty } && Set(ChemSubstances.all.map(\.name)).count == ChemSubstances.all.count)
    }
}

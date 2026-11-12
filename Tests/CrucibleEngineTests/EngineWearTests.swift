import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// From fuel to wear: what is flagged by what a fuel is made of, and the wall between the gas and the coolant.
@Suite struct EngineWearTests {
    private func flags(_ name: String) throws -> [String] { EngineWear.flags(for: try #require(ChemFuels.named(name))) }

    @Test func eachFuelIsFlaggedForWhatItDoesToAnEngine() throws {
        let knock = "knock breaks ring lands and erodes pistons: the bench keeps the spark back from it, and what an engine run into it suffers is not counted"
        #expect(try flags("95") == [knock], "petrol is flagged for knock alone")
        let diesel = try flags("diesel")
        #expect(diesel.count == 3 && diesel[0].hasPrefix("sulphur") && diesel[1].contains("HFRR"), "\(diesel)")
        #expect(try flags("E85").contains { $0.hasPrefix("alcohols attack aluminium") })
        #expect(try flags("CNG").contains { $0.contains("valve-seat recession") })
        let hydrogen = try flags("hydrogen")
        #expect(hydrogen.contains { $0.hasPrefix("hydrogen embrittles") } && hydrogen.contains { $0.contains("valve-seat") } && hydrogen.last == knock)
    }

    @Test func theWallSitsBetweenTheGasAndTheCoolantByTheirResistances() {
        // Gas 300 W/(m² K) at 1400 K, aluminium 8 mm of 150 W/(m K), coolant 5000 W/(m² K) at 90 °C: 3.587e-3 m² K/W in series,
        // q = 1036.85 / 3.587e-3 = 289 kW/m², and the wall is 1400 − q/300 = 436 K on the gas side.
        let (wall, flux) = EngineWear.wallTemperature(
            gasFilm: 300, gasTemperature: 1400, coolantFilm: 5000, coolantTemperature: 363.15, thickness: 0.008, conductivity: 150)
        let resistance = 1.0 / 300 + 0.008 / 150 + 1.0 / 5000
        #expect(abs(flux - (1400 - 363.15) / resistance) < 1e-6 && abs(wall - (1400 - flux / 300)) < 1e-9 && abs(wall - 436.4) < 0.2, "\(wall), \(flux)")
    }
}

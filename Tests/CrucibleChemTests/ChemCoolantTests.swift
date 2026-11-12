import Foundation
import Testing

@testable import CrucibleChem

/// Water and glycol: where they freeze and boil, and how well they take heat off a wall.
@Suite struct ChemCoolantTests {
    @Test func waterInAPipeTakesTheHeatDittusAndBoelterSay() throws {
        // 10 mm at 1 m/s: Re = 997 x 1 x 0.01 / 0.89e-3 = 11 200, Pr = 4181 x 0.89e-3 / 0.607 = 6.13, Nu = 0.023 Re^0.8 Pr^0.4 = 82.5,
        // h = Nu k / D = 5000 W/(m² K).
        let water = ChemCoolant(glycol: .ethylene, share: 0)
        let (coefficient, reynolds) = try water.filmCoefficient(speed: 1, diameter: 0.01, temperature: 298.15)
        #expect(abs(reynolds - 11_203) < 30 && abs(coefficient - 5008) / 5008 < 0.005, "\(coefficient), \(reynolds)")
        // Hot, it is thinner: Vogel's fit gives 0.311 mPa·s at 90 °C, 0.890 at 25 °C.
        #expect(abs((try water.properties(at: 363.15)).viscosity - 0.311e-3) < 0.005e-3)
        let (freezes, boils) = (try water.freezing(), try water.boiling())
        #expect(freezes == 273.15 && abs(boils - 373.15) < 1e-9)
    }

    @Test func glycolKeepsItFromFreezingAndTakesLessHeat() throws {
        let half = ChemCoolant(glycol: .ethylene, share: 0.5), water = ChemCoolant(glycol: .ethylene, share: 0)
        let (freezes, boils) = (try half.freezing(), try half.boiling())
        #expect(abs(freezes - (273.15 - 33.8)) < 1e-9 && abs(boils - (273.15 + 107.2)) < 1e-9)
        let between = try ChemCoolant(glycol: .propylene, share: 0.45).freezing()
        #expect(abs(between - (273.15 - 27.3)) < 1e-9, "between 40 and 50 %: a straight line")
        // Half and half at 25 °C is some 3.5 mPa·s thick, at 90 °C about 0.95 (makers' tables).
        let (cold, hot) = (try half.properties(at: 298.15), try half.properties(at: 363.15))
        #expect(abs(cold.density - (0.5 * 997.05 + 0.5 * 1113.2)) < 1e-9 && (3e-3...5e-3).contains(cold.viscosity) && (0.8e-3...1.1e-3).contains(hot.viscosity), "\(cold), \(hot)")
        let (glycolFilm, _) = try half.filmCoefficient(speed: 1.5, diameter: 0.01, temperature: 363.15)
        let (waterFilm, _) = try water.filmCoefficient(speed: 1.5, diameter: 0.01, temperature: 363.15)
        #expect(glycolFilm < 0.8 * waterFilm, "\(glycolFilm) against \(waterFilm)")
    }

    @Test func whatTheTablesDoNotCoverIsRefused() {
        #expect(throws: ChemCoolant.Problem("the glycol's share must be 0 to 60 % by volume: past that the tables stop")) { try ChemCoolant(glycol: .ethylene, share: 0.7).freezing() }
        #expect(throws: ChemCoolant.Problem("Dittus and Boelter hold for turbulent flow, a Reynolds number above 10 000; here it is 560")) {
            try ChemCoolant(glycol: .ethylene, share: 0).filmCoefficient(speed: 0.05, diameter: 0.01, temperature: 298.15)
        }
    }
}

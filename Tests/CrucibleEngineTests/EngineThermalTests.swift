import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// The oil's heat, and the engine, its coolant, walls and oil settled together.
@Suite(.serialized) struct EngineThermalTests {
    private let cooler = EngineOilCooling(share: 0.6, coolerConductance: 150, sumpConductance: 15, flow: 0.4e-3, pumpReference: 3000)

    @Test func theOilSettlesWhereItsHeatLeaves() {
        // 3 kW of friction, 60 % of it into 860 kg/m³ of oil at 2100 J/(kg K) pumped at 0.4 l/s: the cooler, ε = 1 − e^(−UA/C) on the
        // oil's side, and the sump to the air take it away; the oil sits above the coolant.
        let found = cooler.settle(friction: 3000, oil: EngineOil.reference.oil, rpm: 3000, coolant: 363.15, air: 293.15)
        let rate = 860 * 0.4e-3 * 2100.0, effectiveness = 1 - exp(-150 / rate)
        #expect(abs(found.toCoolant - effectiveness * rate * (found.temperature - 363.15)) < 1e-9 && abs(found.toAir - 15 * (found.temperature - 293.15)) < 1e-9)
        #expect(abs(found.toCoolant + found.toAir - 1800) < 1e-9 && found.temperature > 363.15, "\(found)")
    }

    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    @Test func theEngineItsCoolantAndItsOilAgree() throws {
        // The two-litre four at 4000 rpm and 30 m/s: run at the walls and oil the circuits leave, it gives the coolant what the radiator
        // sheds, the wall between its gas and coolant, the oil above the coolant.
        let spec = EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.05e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 140e5)
        let circuit = EngineCoolingCircuit(
            coolant: ChemCoolant(glycol: .ethylene, share: 0.5), pumpFlow: 1.5e-3, pumpReference: 3000, thermostatOpens: 361.15, thermostatFull: 373.15,
            radiatorArea: 0.3, radiatorConductance: 1000, ratedAirSpeed: 5, ramShare: 0.4, fanSpeed: 4, fanOn: 373.15)
        let found = try EngineThermal.settle(
            spec, fuel: ChemFuels.named("95")!, rpm: 4000, cooling: circuit, oilCooling: cooler, vehicleSpeed: 30, ambient: (293.15, 101_325),
            gallery: (speed: 1.5, diameter: 0.010), wall: (thickness: 0.008, conductivity: 150))
        let friction = found.point.fmep * spec.geometry.displacement * 4 * 4000 / 120
        let given = found.point.heatToWalls + 0.4 * friction
        #expect(abs(found.coolant.rejected / given - 1) < 0.01, "\(found.coolant.rejected) W shed, \(given) W given")
        #expect(found.wallTemperature > found.coolant.coolantTemperature && found.wallTemperature < found.point.gasTemperature, "\(found.wallTemperature)")
        #expect(found.oilTemperature > found.coolant.coolantTemperature && found.iterations < 30, "\(found.oilTemperature), \(found.iterations)")
        // The wall is the gas film's, the wall's and the gallery's coolant film's series at the coolant's temperature, within the tenth
        // of a kelvin the settling stops at.
        let film = try ChemCoolant(glycol: .ethylene, share: 0.5).filmCoefficient(speed: 1.5, diameter: 0.010, temperature: found.coolant.coolantTemperature).coefficient
        let wall = EngineWear.wallTemperature(
            gasFilm: found.point.gasFilm, gasTemperature: found.point.gasTemperature, coolantFilm: film, coolantTemperature: found.coolant.coolantTemperature,
            thickness: 0.008, conductivity: 150).wall
        #expect(abs(found.wallTemperature - wall) < 1e-9, "\(found.wallTemperature) against \(wall)")
    }
}

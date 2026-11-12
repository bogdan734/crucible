import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// Two of the paths by which a fuel reaches the result before it burns (`docs/research/2026-11-12-fuels-note.md` §2): the air a gas
/// takes the place of, and the cooling of the charge as a liquid evaporates.
@Suite struct EngineFuelPathTests {
    private func pure(_ name: String, _ state: ChemFuel.State) throws -> ChemFuel {
        ChemFuel(name: name, mixture: ChemMixture([(try #require(ChemSubstances.named(name)), 1)], basis: .mass), state: state, source: "test")
    }

    private var twoLitre: EngineSpec {
        let degree = Double.pi / 180
        return EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: 10 * degree, intakeClosesAfterBottom: 50 * degree, exhaustOpensBeforeBottom: 50 * degree,
                exhaustClosesAfterTop: 10 * degree, intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 1e5, intakeTemperature: 300, exhaustPressure: 1.05e5, lambda: 1, burnDuration: 50 * degree, combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 120e5)
    }

    @Test func aGasTakesThePlaceOfAirByItsMoles() throws {
        // The note: by volume, in a stoichiometric mixture, methane 9.5 %, propane 4.0 %, hydrogen 29.5 %, petrol vapour under 2 %.
        for (name, wanted) in [("methane", 0.095), ("propane", 0.040), ("hydrogen", 0.295)] {
            let found = try EngineFuelPaths.displacedAir(fuel: try pure(name, .gas), lambda: 1)
            #expect(abs(found - wanted) < 0.002, "\(name): \(found)")
        }
        let vapour = try EngineFuelPaths.displacedAir(fuel: try #require(ChemFuels.named("95")), lambda: 1)
        let lean = try EngineFuelPaths.displacedAir(fuel: try pure("methane", .gas), lambda: 2)
        #expect((0.015...0.02).contains(vapour) && lean < 0.05, "\(vapour), \(lean)")
    }

    @Test func aLiquidCoolsTheChargeByItsHeatOfEvaporation() throws {
        // The note: about 21 K for petrol, 80 K for ethanol, 122 K for methanol; methanol's heat of evaporation at 25 °C here gives 129 K.
        let petrol = try EngineFuelPaths.chargeCooling(fuel: try #require(ChemFuels.named("95")), lambda: 1)
        let ethanol = try EngineFuelPaths.chargeCooling(fuel: try pure("ethanol", .liquid), lambda: 1)
        let methanol = try EngineFuelPaths.chargeCooling(fuel: try pure("methanol", .liquid), lambda: 1)
        let gas = try EngineFuelPaths.chargeCooling(fuel: try #require(ChemFuels.named("CNG")), lambda: 1)
        #expect(abs(petrol - 21) < 1 && abs(ethanol - 80) < 4 && abs(methanol - 122) < 9 && gas == 0, "\(petrol), \(ethanol), \(methanol), \(gas) K")
    }

    @Test func fuelInjectedIntoTheCylinderMixesWithTheChargeItFinds() throws {
        // Air at 400 K and a bar, a twentieth of it burnt, gets its fuel at 300 K once the intake has shut.
        let closing = -130 * Double.pi / 180
        func inject(_ fuel: ChemFuel) throws -> (mass: Double, temperature: Double, residual: Double) {
            let fresh = try EngineMixture(fuel: fuel, lambda: 1, residual: 0)
            let volume = twoLitre.geometry.volume(at: closing), air = fresh.withoutFuel()
            let gas = 0.95 * (try air.unburnt(400)).gasConstant + 0.05 * (try air.burnt(400, pressure: 1e5)).gasConstant
            let end = EngineExchange.End(mass: 1e5 * volume / (gas * 400), temperature: 400, pressure: 1e5, burnt: 0.05, work: 0, pumping: 0, filmIntegral: 0, filmTemperatureIntegral: 0, exhaustTemperature: 400, heatLoss: 0)
            let evaporation = fuel.state == .liquid ? try fuel.evaporationHeat() : 0
            let (mass, temperature, residual) = try EngineBench.injected(end, spec: twoLitre, fresh: fresh, closing: closing, evaporation: evaporation)
            let added = end.mass * 0.95 * fresh.fuelShare / (1 - fresh.fuelShare)
            #expect(abs(mass - end.mass - added) < 1e-15 && abs(residual - end.mass * 0.05 / mass) < 1e-12, "\(fuel.name)")
            return (mass, temperature, residual)
        }
        // The cylinder is shut, so the charge cools at constant volume: ethanol's heat of evaporation, 92 kJ for each kilogram of
        // charge, over c_v ≈ 0.72 kJ/(kg·K) is about 120 K. Methane brings its own flow work, R T ≈ 155 kJ/kg, which nearly pays for
        // warming it by 100 K: the charge loses about 2 K.
        let ethanol = try inject(try pure("ethanol", .liquid)), methane = try inject(try pure("methane", .gas))
        #expect((100...140).contains(400 - ethanol.temperature) && (0.5...5).contains(400 - methane.temperature), "\(ethanol), \(methane)")
    }

    @Test func gasThroughThePortCostsTheAirItDisplacesButNotInTheCylinder() throws {
        let petrol = try EngineBench.sweep(twoLitre, fuel: try #require(ChemFuels.named("95")), speeds: [3000])[0]
        let natural = try #require(ChemFuels.named("CNG"))
        let port = try EngineBench.sweep(twoLitre, fuel: natural, speeds: [3000])[0]
        var direct = twoLitre
        direct.delivery = .direct
        let cylinder = try EngineBench.sweep(direct, fuel: natural, speeds: [3000])[0]
        // Methane keeps 1.6 % less energy per kilogram of air than petrol, and petrol's evaporation cools its charge a little: within 5 %.
        #expect(port.torque < 0.93 * petrol.torque && abs(cylinder.torque / petrol.torque - 1) < 0.05, "petrol \(petrol.torque), port \(port.torque), direct \(cylinder.torque)")
        #expect(cylinder.volumetricEfficiency > port.volumetricEfficiency + 0.05, "\(cylinder.volumetricEfficiency) against \(port.volumetricEfficiency)")
    }

    @Test func eightyFiveBurnsMoreFuelForTheSameTorqueAndCoolsTheCharge() throws {
        let petrol = try EngineBench.sweep(twoLitre, fuel: try #require(ChemFuels.named("95")), speeds: [3000])[0]
        let e85 = try EngineBench.sweep(twoLitre, fuel: try #require(ChemFuels.named("E85")), speeds: [3000])[0]
        let fuelRatio = e85.specificConsumption * e85.power / (petrol.specificConsumption * petrol.power)
        // Nearly the same energy per kilogram of air; the colder charge and the cooler burning add some torque, not much.
        #expect(fuelRatio > 1.4 && e85.torque > petrol.torque && e85.torque < 1.15 * petrol.torque, "fuel x\(fuelRatio), torque \(e85.torque) against \(petrol.torque)")
        #expect(e85.volumetricEfficiency > petrol.volumetricEfficiency, "the colder charge is denser: \(e85.volumetricEfficiency) against \(petrol.volumetricEfficiency)")
    }
}

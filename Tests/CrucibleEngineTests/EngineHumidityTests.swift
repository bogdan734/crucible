import CrucibleChem
import CrucibleCore
import CrucibleWorld
import Foundation
import Testing

@testable import CrucibleEngine

/// Water in the air an engine breathes: it takes the place of air in the charge, and the mixture is set by the dry air.
@Suite struct EngineHumidityTests {
    private func degrees(_ value: Double) -> Double { value * .pi / 180 }

    /// The two-litre four of the bench tests at 30 °C and 1013.25 hPa in the intake.
    private var twoLitre: EngineSpec {
        EngineSpec(
            geometry: EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10), cylinders: 4,
            valves: EngineValves(
                intakeOpensBeforeTop: degrees(10), intakeClosesAfterBottom: degrees(50), exhaustOpensBeforeBottom: degrees(50),
                exhaustClosesAfterTop: degrees(10), intakeDiameter: 0.032, exhaustDiameter: 0.028, intakeLift: 0.0095, exhaustLift: 0.0085,
                perCylinder: 2, discharge: 0.6),
            intakePressure: 101_325, intakeTemperature: 303.15, exhaustPressure: 1.05e5, lambda: 1, burnDuration: degrees(50), combustionEfficiency: 0.98,
            wallTemperature: 450, frictionScale: 1, pressureLimit: 120e5)
    }

    private let petrol = ChemFuels.named("95")!

    @Test func dampAirKeepsTheMixtureOfItsDryAir() throws {
        // With 4 % of the air's molecules water the charge is lighter in air, but λ is the dry air's: the fuel per kilogram of dry air is
        // 1 / (λ (A/F)ₛ) as before, to 1e-12.
        let damp = try EngineMixture(fuel: petrol, lambda: 1, residual: 0, vapour: 0.04)
        let water = ChemSubstances.named("H2O")!.molarMass, moist = 0.96 * ChemAir.molarMass + 0.04 * water
        let dryAir = (1 - damp.fuelShare) * 0.96 * ChemAir.molarMass / moist
        #expect(abs(damp.fuelShare / dryAir * (try petrol.stoichiometricAirFuel()) - 1) < 1e-12, "\(damp.fuelShare)")
        #expect(abs(ChemAir.molarMass(vapour: 0.04) - moist) < 1e-15 && ChemAir.molarMass(vapour: 0) == ChemAir.molarMass)
        // The water is in the air: 4 % of its molecules, the dry air's parts in the 96 % left, and it carries more heat a kelvin than dry
        // air does (water vapour about 1.9 kJ/(kg·K) against air's 1.0).
        let parts = ChemAir.parts(vapour: 0.04)
        #expect(parts.first { $0.substance.name == "H2O" }?.share == 0.04 && abs(parts.reduce(0) { $0 + $1.share } - 1) < 1e-15)
        let dry = try EngineMixture(fuel: petrol, lambda: 1, residual: 0)
        #expect(try damp.withoutFuel().unburnt(300).heatCapacity > dry.withoutFuel().unburnt(300).heatCapacity)
    }

    @Test func aDampDayCostsPowerAsItsDryAirsPressure() throws {
        // At 30 °C saturated air holds 4.24 kPa of water (Magnus), 4.2 % of the molecules. The cylinders fill with as many molecules as
        // when dry, fewer of them air: the fuel and the power fall as the dry air's pressure, 1 − x, as the correction of an engine's power
        // to dry air has it (SAE J1349, as remembered: не проверено), within 1 %.
        let vapour = WorldHumidity.vapourFraction(pressure: 101_325, temperature: 303.15, relativeHumidity: 1)
        var damp = twoLitre
        damp.intakeVapour = vapour
        let dry = try EngineBench.sweep(twoLitre, fuel: petrol, speeds: [4000])[0], wet = try EngineBench.sweep(damp, fuel: petrol, speeds: [4000])[0]
        let fuel = { (point: EnginePoint) in point.power * point.specificConsumption }
        #expect(abs(vapour - 0.0419) < 0.0005 && abs(wet.power / dry.power - (1 - vapour)) < 0.01, "\(wet.power / dry.power) against \(1 - vapour)")
        #expect(abs(fuel(wet) / fuel(dry) - (1 - vapour)) < 0.01, "\(fuel(wet) / fuel(dry))")
        // The cylinder fills by volume as before: its volumetric efficiency, on the moist air's own density, within 0.5 %.
        #expect(abs(wet.volumetricEfficiency / dry.volumetricEfficiency - 1) < 0.005, "\(wet.volumetricEfficiency) against \(dry.volumetricEfficiency)")
    }

    @Test func anEnginesHumidityIsReadAsItsVapour() throws {
        // A preset engine told its air is saturated at its 27 °C and 1 bar takes in water as Magnus has it there.
        var registry = CrucibleCore.ComponentRegistry()
        try EngineKinds.register(in: &registry)
        let preset = try #require(EnginePresets.all.first { $0.id == "i4-1.8" })
        var component = preset.component(id: "engine1", parent: nil)
        component.values["intakeHumidity"] = .number(1)
        let graph = try CrucibleCore.ModelGraph().applying(.add(component), registry: registry).graph
        let spec = try EngineKinds.bench(of: "engine1", in: graph, registry: registry).spec
        #expect(abs(spec.intakeVapour - WorldHumidity.vapourFraction(pressure: 1e5, temperature: 300, relativeHumidity: 1)) < 1e-15 && spec.intakeVapour > 0.03)
    }
}

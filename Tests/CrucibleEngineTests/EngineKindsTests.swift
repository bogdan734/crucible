import CrucibleChem
import CrucibleCore
import Foundation
import Testing

@testable import CrucibleEngine

/// The engine and the fuel as components: what the bench reads off them.
@Suite struct EngineKindsTests {
    private var registry: ComponentRegistry {
        var registry = ComponentRegistry()
        do { try EngineKinds.register(in: &registry) } catch { Issue.record("\(error)") }
        return registry
    }

    private func graph(_ components: [Component]) throws -> ModelGraph {
        try components.reduce(ModelGraph()) { try $0.applying(.add($1), registry: registry).graph }
    }

    @Test func anEngineOfDefaultsIsTheTwoLitreFourOnPetrol() throws {
        let setup = try EngineKinds.bench(of: "engine", in: try graph([Component(id: "engine", kind: "engine", name: "Мотор")]), registry: registry)
        #expect(setup.spec.geometry == EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10) && setup.spec.cylinders == 4)
        #expect(setup.layout.kind == .inline && setup.fuel.name == "95" && setup.spec.delivery == .port && setup.reciprocatingMass == 0.5)
        #expect(setup.speeds.count == 25 && abs(setup.speeds[0] - 1000) < 1e-9 && abs(setup.speeds[24] - 7000) < 1e-9)
        #expect(abs(setup.spec.valves.intakeOpensBeforeTop - 10 * .pi / 180) < 1e-12 && abs(setup.spec.burnDuration - 40 * .pi / 180) < 1e-12)
    }

    @Test func aFuelOfOnesOwnUnderTheEngineIsBurntInsteadOfThePreset() throws {
        let own = Component(
            id: "blend", kind: "fuel", name: "Спирт с изооктаном", parent: "engine",
            values: [
                "part1": .choice("C2H5OH"), "share1": .number(0.85), "part2": .choice("C8H18"), "share2": .number(0.15), "basis": .choice("volume"),
                "ron": .number(105),
            ])
        let setup = try EngineKinds.bench(of: "engine", in: try graph([Component(id: "engine", kind: "engine", name: "Мотор"), own]), registry: registry)
        #expect(setup.fuel.name == "Спирт с изооктаном" && setup.fuel.mixture.parts.map(\.substance.name) == ["C2H5OH", "C8H18"])
        #expect(setup.fuel.mixture.basis == .volume && setup.fuel.state == .liquid && setup.fuel.ratings == ChemFuel.Ratings(ron: 105))
        #expect(abs(try setup.fuel.stoichiometricAirFuel() - 9.85) < 0.1, "between ethanol's 9.0 and isooctane's 15.1")
    }

    @Test func aSubstanceOfOnesOwnUnderTheFuelIsAPartOfIt() throws {
        // Isooctane from the table with a fifth of isobutanol and a tenth of propanol, substances of one's own lying under the fuel, in
        // the order of their ids: all are its parts, and the estimates in them show in how far its heating value may be off. A substance
        // with no share, one outside the fuel and a component of another kind under it are passed over.
        let engine = Component(id: "engine", kind: "engine", name: "Мотор")
        let fuel = Component(id: "blend", kind: "fuel", name: "С изобутанолом", parent: "engine", values: ["part1": .choice("C8H18"), "share1": .number(0.8)])
        let butanol = Component(id: "sub1", kind: "substance", name: "Изобутанол", parent: "blend", values: ["structure": .text("CC(C)CO"), "share": .number(0.2)])
        let spare = Component(id: "sub2", kind: "substance", name: "Запас", parent: "blend", values: ["structure": .text("CCO"), "share": .number(0)])
        let propanol = Component(id: "sub3", kind: "substance", name: "Пропанол", parent: "blend", values: ["structure": .text("CCCO"), "share": .number(0.1)])
        let outside = Component(id: "sub0", kind: "substance", name: "Отдельно", values: ["structure": .text("CCCCO")])
        let inner = Component(id: "inner", kind: "fuel", name: "Вложенное", parent: "blend")
        let setup = try EngineKinds.bench(of: "engine", in: try graph([engine, fuel, butanol, spare, propanol, outside, inner]), registry: registry)
        #expect(setup.fuel.mixture.parts.map(\.substance.name) == ["C8H18", "Изобутанол", "Пропанол"] && setup.fuel.mixture.parts.map(\.share) == [0.8, 0.2, 0.1])
        #expect(try setup.fuel.estimatedParts.map(\.name) == ["Изобутанол", "Пропанол"] && setup.fuel.lowerHeatingValueSpread() > 0)
        let heat = try setup.fuel.lowerHeatingValue()
        #expect(heat > 33e6 && heat < 44.5e6, "between isobutanol's 33 and isooctane's 44.3 MJ/kg: \(heat)")
        // A substance that cannot be read stops the bench with its reason.
        let broken = Component(id: "sub1", kind: "substance", name: "Не то", parent: "blend", values: ["structure": .text("C1CC")])
        #expect(throws: EngineKinds.Problem("substance sub1: a ring or a branch is left open")) {
            try EngineKinds.bench(of: "engine", in: try graph([engine, fuel, broken]), registry: registry)
        }
    }

    @Test func theCoolantIsWaterOrWaterWithAGlycol() throws {
        let plain = try EngineKinds.bench(of: "engine", in: try graph([Component(id: "engine", kind: "engine", name: "Мотор")]), registry: registry)
        #expect(plain.coolant == ChemCoolant(glycol: .ethylene, share: 0.5) && abs(plain.coolantTemperature - 363.15) < 1e-9)
        let water = Component(id: "engine", kind: "engine", name: "Мотор", values: ["coolant": .choice("water"), "glycolShare": .number(0.4)])
        #expect(try EngineKinds.bench(of: "engine", in: try graph([water]), registry: registry).coolant.share == 0, "water has no glycol whatever its share says")
        let propylene = Component(id: "engine", kind: "engine", name: "Мотор", values: ["coolant": .choice("propylene"), "glycolShare": .number(0.4)])
        #expect(try EngineKinds.bench(of: "engine", in: try graph([propylene]), registry: registry).coolant == ChemCoolant(glycol: .propylene, share: 0.4))
    }

    @Test func everyNameOfAnEngineParameterFindsIt() throws {
        // A word that names two parameters names neither, so each name is the parameter's own.
        let graph = try graph([Component(id: "engine", kind: "engine", name: "Мотор")])
        let engine = try #require(graph.components["engine"])
        for parameter in EngineKinds.engine.parameters {
            for name in parameter.names.values.joined() {
                #expect(graph.parameter(named: name, of: engine, registry: registry)?.key == parameter.key, "«\(name)» of \(parameter.key.raw)")
            }
        }
    }

    @Test func aTurboDieselIsReadWithItsChargerOilAndPhaser() throws {
        let diesel = Component(
            id: "engine", kind: "engine", name: "Дизель",
            values: [
                "ignition": .choice("compression"), "injectionTiming": .number(6 * .pi / 180), "fuel": .choice("diesel"), "knockK": .number(-0.5),
                "oilGrade": .choice("0W-20"), "oilTemperature": .number(373.15), "charger": .choice("turbo"), "boostPressure": .number(2.4e5),
                "turbineThroat": .number(0.025), "intercoolerEffectiveness": .number(0.8), "intercoolerDrop": .number(4e3), "compressorChoke": .number(0.2),
                "intakeShift": .number(5 * .pi / 180), "intakePhaser": .number(25 * .pi / 180),
            ])
        let spec = try EngineKinds.bench(of: "engine", in: try graph([diesel]), registry: registry).spec
        #expect(spec.ignition == .compression && abs(spec.injectionTiming - 6 * .pi / 180) < 1e-12 && spec.knockK == -0.5)
        #expect(spec.oil == EngineOil.named("0W-20") && spec.oilTemperature == 373.15)
        guard case .turbo(let turbo)? = spec.boost else { Issue.record("no turbocharger: \(String(describing: spec.boost))"); return }
        // A throat of 25 mm passes as 4.909 cm²; the cooler loses 4 kPa at 0.1 kg/s, 4e5 Pa per (kg/s)².
        #expect(turbo.boost == 2.4e5 && turbo.compressorEfficiency == 0.72 && turbo.turbineEfficiency == 0.7 && turbo.mechanicalEfficiency == 0.95 && turbo.choke == 0.2)
        #expect(abs(turbo.turbineArea - 4.9087e-4) < 1e-8 && turbo.intercooler == EngineIntercooler(effectiveness: 0.8, loss: 4e5), "\(turbo)")
        // ±25° about a shift of 5°: from 20° early to 30° late; the exhaust has no phaser.
        let range = try #require(spec.valves.intakeRange)
        #expect(abs(range.lowerBound + 20 * .pi / 180) < 1e-12 && abs(range.upperBound - 30 * .pi / 180) < 1e-12 && spec.valves.exhaustRange == nil)
        #expect(abs(spec.valves.intakeShift - 5 * .pi / 180) < 1e-12 && spec.intakeDucts == nil && spec.exhaustDucts == nil, "no pipes unless asked")
    }

    @Test func theCoolingCircuitIsRead() throws {
        // A default engine has the car's circuit of the circuit tests; a thermostat set backwards is refused.
        let setup = try EngineKinds.bench(of: "engine", in: try graph([Component(id: "engine", kind: "engine", name: "Мотор")]), registry: registry)
        let wanted = EngineCoolingCircuit(
            coolant: ChemCoolant(glycol: .ethylene, share: 0.5), pumpFlow: 1.5e-3, pumpReference: 3000, thermostatOpens: 361.15, thermostatFull: 373.15,
            radiatorArea: 0.3, radiatorConductance: 1000, ratedAirSpeed: 5, ramShare: 0.4, fanSpeed: 4, fanOn: 373.15)
        #expect(setup.cooling.pumpFlow == wanted.pumpFlow && abs(setup.cooling.pumpReference - 3000) < 1e-9 && setup.cooling.radiatorConductance == 1000)
        #expect(setup.cooling.thermostatOpens == 361.15 && setup.cooling.fanSpeed == 4 && setup.cooling.coolant == wanted.coolant, "\(setup.cooling)")
        #expect(setup.oilCooling == EngineOilCooling(share: 0.6, coolerConductance: 150, sumpConductance: 15, flow: 0.4e-3, pumpReference: setup.cooling.pumpReference))
        let backwards = Component(id: "engine", kind: "engine", name: "Мотор", values: ["thermostatOpens": .number(375), "thermostatFull": .number(365)])
        #expect(throws: EngineKinds.Problem("the thermostat must be fully open above where it starts to open")) {
            try EngineKinds.bench(of: "engine", in: try graph([backwards]), registry: registry)
        }
    }

    @Test func pipesAndASuperchargerAreRead() throws {
        let piped = Component(id: "engine", kind: "engine", name: "Мотор", values: ["ducts": .choice("tuned"), "intakeRunnerLength": .number(0.3)])
        let spec = try EngineKinds.bench(of: "engine", in: try graph([piped]), registry: registry).spec
        #expect(spec.intakeDucts == EngineDucts(runnerLength: 0.3, runnerDiameter: 0.04, volume: 3e-3, pipeLength: 0.3, pipeDiameter: 0.06, wallTemperature: 320))
        #expect(spec.exhaustDucts == EngineDucts(runnerLength: 0.5, runnerDiameter: 0.035, volume: 1e-3, pipeLength: 1, pipeDiameter: 0.045, wallTemperature: 600))
        let blown = Component(
            id: "engine", kind: "engine", name: "Мотор", values: ["charger": .choice("supercharger"), "boostPressure": .number(1.6e5), "intercoolerEffectiveness": .number(0)])
        let charged = try EngineKinds.bench(of: "engine", in: try graph([blown]), registry: registry).spec
        #expect(charged.boost == .supercharger(EngineSupercharger(displacement: 1e-3, ratio: 2, volumetricEfficiency: 0.8, efficiency: 0.6, boost: 1.6e5)))
    }

    @Test func whatTheBenchCannotRunIsNamed() throws {
        let seven = Component(id: "engine", kind: "engine", name: "Мотор", values: ["cylinders": .integer(7)])
        #expect(throws: EngineKinds.Problem("an inline engine has 1 to 6 or 8 cylinders")) { try EngineKinds.bench(of: "engine", in: try graph([seven]), registry: registry) }
        let empty = Component(id: "blend", kind: "fuel", name: "Пусто", parent: "engine", values: ["share1": .number(0)])
        #expect(throws: EngineKinds.Problem("fuel blend has no substance with a share above 0")) {
            try EngineKinds.bench(of: "engine", in: try graph([Component(id: "engine", kind: "engine", name: "Мотор"), empty]), registry: registry)
        }
        #expect(throws: EngineKinds.Problem("blend is a fuel; the bench runs an engine")) {
            try EngineKinds.bench(of: "blend", in: try graph([Component(id: "engine", kind: "engine", name: "Мотор"), empty]), registry: registry)
        }
    }
}

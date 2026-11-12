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

    @Test func theCoolantIsWaterOrWaterWithAGlycol() throws {
        let plain = try EngineKinds.bench(of: "engine", in: try graph([Component(id: "engine", kind: "engine", name: "Мотор")]), registry: registry)
        #expect(plain.coolant == ChemCoolant(glycol: .ethylene, share: 0.5) && abs(plain.coolantTemperature - 363.15) < 1e-9)
        let water = Component(id: "engine", kind: "engine", name: "Мотор", values: ["coolant": .choice("water"), "glycolShare": .number(0.4)])
        #expect(try EngineKinds.bench(of: "engine", in: try graph([water]), registry: registry).coolant.share == 0, "water has no glycol whatever its share says")
        let propylene = Component(id: "engine", kind: "engine", name: "Мотор", values: ["coolant": .choice("propylene"), "glycolShare": .number(0.4)])
        #expect(try EngineKinds.bench(of: "engine", in: try graph([propylene]), registry: registry).coolant == ChemCoolant(glycol: .propylene, share: 0.4))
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

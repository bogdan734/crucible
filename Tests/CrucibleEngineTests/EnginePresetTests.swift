import CrucibleChem
import CrucibleCore
import Foundation
import Testing

@testable import CrucibleEngine

/// The presets on the bench against what their makers state (`Validation/refs/engines.json`): of the six without charging, the three the
/// common constants were fitted on within 10 % and the three held out within 15 %; the two turbocharged ones within 15 % at three speeds.
@Suite struct EnginePresetTests {
    private func bench(_ preset: EnginePreset) throws -> EngineKinds.Bench {
        var registry = ComponentRegistry()
        try EngineKinds.register(in: &registry)
        let graph = try ModelGraph().applying(.add(preset.component(id: ComponentID(preset.id), parent: nil)), registry: registry).graph
        return try EngineKinds.bench(of: ComponentID(preset.id), in: graph, registry: registry)
    }

    @Test(arguments: [("i4-1.8", 0.10), ("i6-3.0", 0.10), ("v6-3.5", 0.10), ("i4-2.0-rev", 0.15), ("v8-6.2", 0.15), ("i4-2.0-di", 0.15)])
    func thePeaksAreThoseOfThePassport(_ id: String, _ tolerance: Double) throws {
        let preset = try #require(EnginePresets.all.first { $0.id == id })
        let setup = try bench(preset)
        let points = try EngineBench.sweep(setup.spec, fuel: setup.fuel, speeds: setup.speeds)
        let torque = try #require(points.map(\.torque).max()), power = try #require(points.map(\.power).max())
        #expect(abs(torque / preset.passport.torque - 1) < tolerance, "\(id): \(torque) N·m against \(preset.passport.torque)")
        #expect(abs(power / preset.passport.power - 1) < tolerance, "\(id): \(power / 1000) kW against \(preset.passport.power / 1000)")
    }

    @Test(arguments: ["i4-2.0-tsi", "i4-2.0-tdi"])
    func aTurboPresetHoldsItsPassportAtThreeSpeeds(_ id: String) throws {
        // The torque at both ends of its plateau and the power at the top of its band.
        let preset = try #require(EnginePresets.all.first { $0.id == id })
        let plateau = try #require(preset.passport.plateauFrom)
        let setup = try bench(preset)
        let points = try EngineBench.sweep(setup.spec, fuel: setup.fuel, speeds: [plateau, preset.passport.torqueSpeed, preset.passport.powerSpeed])
        for point in points.prefix(2) {
            #expect(abs(point.torque / preset.passport.torque - 1) < 0.15, "\(id) at \(point.rpm) rpm: \(point.torque) N·m against \(preset.passport.torque)")
        }
        #expect(abs(points[2].power / preset.passport.power - 1) < 0.15, "\(id) at \(points[2].rpm) rpm: \(points[2].power / 1000) kW against \(preset.passport.power / 1000)")
        #expect(points.allSatisfy { $0.warnings.isEmpty }, "\(points.map(\.warnings))")
    }

    @Test func everyPresetNamesItsSourceAndKeepsItsLayout() throws {
        #expect(EnginePresets.all.count == 8 && Set(EnginePresets.all.map(\.id)).count == 8 && EnginePresets.all.allSatisfy { !$0.source.isEmpty })
        let eight = try bench(try #require(EnginePresets.all.first { $0.id == "v8-6.2" }))
        #expect(eight.layout.kind == .vee && eight.layout.cylinders.count == 8 && eight.spec.valves.perCylinder == 1 && eight.spec.cylinders == 8)
        let direct = try bench(try #require(EnginePresets.all.first { $0.id == "i4-2.0-di" }))
        #expect(direct.spec.delivery == .direct && direct.spec.geometry.compressionRatio == 13 && direct.fuel.name == "95")
        let diesel = try bench(try #require(EnginePresets.all.first { $0.id == "i4-2.0-tdi" }))
        #expect(diesel.spec.ignition == .compression && diesel.fuel.name == "diesel" && diesel.spec.boost != nil && diesel.spec.lambda > 1.2)
    }
}

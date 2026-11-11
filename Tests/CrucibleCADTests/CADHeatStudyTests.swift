import Foundation
import Testing

@testable import CrucibleCAD

/// What a heat study must say before a solver sees it, and the thermal numbers of the materials; no FreeCAD needed.
@Suite struct CADHeatStudyTests {
    private func steel() throws -> CADMaterial { try #require(CADMaterials.named("steel")) }
    private let left = CADRegion(face: "left")

    @Test func everyMaterialOfTheListCanBeHeated() {
        for material in CADMaterials.all {
            #expect((material.conductivity ?? 0) > 0 && (material.expansion ?? 0) > 0 && (material.specificHeat ?? 0) > 0, "\(material.name)")
        }
    }

    @Test func aStudyWithAWayOutForTheHeatIsReadyAndOneWithoutIsRefused() throws {
        let held = CADHeldTemperature(region: left, kelvin: 373.15)
        #expect(CADHeatStudy(material: try steel(), held: [held]).problem() == nil)
        #expect(CADHeatStudy(material: try steel(), convection: [CADConvection(coefficient: 10, ambient: 293.15)], power: 5).problem() == nil)
        let closed = CADHeatStudy(material: try steel(), inflows: [CADHeatInflow(region: left, watts: 5)], power: 5)
        #expect(closed.problem()?.contains("no way out") == true, "\(closed.problem() ?? "")")
    }

    @Test func aMaterialWithoutTheNumbersTheStudyNeedsIsRefused() throws {
        var bare = try steel()
        bare.conductivity = nil
        let held = [CADHeldTemperature(region: left, kelvin: 373.15)]
        #expect(CADHeatStudy(material: bare, held: held).problem()?.contains("thermal conductivity") == true)
        var stiff = try steel()
        stiff.expansion = nil
        #expect(CADHeatStudy(material: stiff, held: held).problem() == nil, "without supports the expansion is not needed")
        #expect(CADHeatStudy(material: stiff, held: held, supports: [left]).problem()?.contains("thermal expansion") == true)
    }

    @Test func gravityIsFeltOnlyWhereThePartIsHeld() throws {
        let held = [CADHeldTemperature(region: left, kelvin: 373.15)]
        #expect(CADHeatStudy(material: try steel(), held: held, supports: [left], gravity: SIMD3(0, 0, -9.81)).problem() == nil)
        #expect(CADHeatStudy(material: try steel(), held: held, gravity: SIMD3(0, 0, -9.81)).problem()?.contains("supports") == true)
        #expect(CADHeatStudy(material: try steel(), held: held, supports: [left], gravity: .zero).problem()?.contains("gravity") == true)
    }

    @Test func numbersThatMeanNothingAreRefusedByName() throws {
        let held = [CADHeldTemperature(region: left, kelvin: 373.15)]
        #expect(CADHeatStudy(material: try steel(), held: [CADHeldTemperature(region: left, kelvin: -5)]).problem()?.contains("above absolute zero") == true)
        #expect(CADHeatStudy(material: try steel(), held: held, convection: [CADConvection(coefficient: 0, ambient: 293.15)]).problem()?.contains("film coefficient") == true)
        #expect(CADHeatStudy(material: try steel(), held: held, inflows: [CADHeatInflow(region: left, watts: .nan)]).problem()?.contains("watts") == true)
        #expect(CADHeatStudy(material: try steel(), held: held, power: -1).problem()?.contains("power") == true)
        #expect(CADHeatStudy(material: try steel(), held: held, probes: [[0, .infinity, 0]]).problem()?.contains("probe") == true)
        #expect(CADHeatStudy(material: try steel(), held: [CADHeldTemperature(region: CADRegion(face: "up"), kelvin: 300)]).problem()?.contains("held temperature 1") == true)
    }
}

import CrucibleCore
import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// What a set of parts weighs together and where the mass of the whole is centred, from the parts as they stand in the assembly.
struct CADAssemblyMassTests {
    private func part(_ id: String, volume: Double, centre: SIMD3<Double>, material: String?, pose: CADPose = .identity) -> CADAssemblyMass.Part {
        CADAssemblyMass.Part(id: ComponentID(id), volume: volume, centerOfMass: centre, material: material.flatMap(CADMaterials.named), pose: pose)
    }

    @Test func theCentreOfTheWholeIsTheMassWeightedCentreOfThePartsWhereTheyStand() throws {
        // 7.85 kg of steel whose own centre is 0.1 m along x, moved to x = 1; 5.4 kg of aluminium whose own centre is 0.2 m along y,
        // turned a quarter turn about z, which lays it along -x.
        let whole = try #require(
            CADAssemblyMass([
                part("a", volume: 1e-3, centre: [0.1, 0, 0], material: "steel", pose: CADPose(position: [1, 0, 0])),
                part("b", volume: 2e-3, centre: [0, 0.2, 0], material: "aluminium", pose: CADPose(rotation: [0, 0, .pi / 2])),
            ]))
        #expect(abs(whole.mass - 13.25) < 1e-12, "\(whole.mass)")
        let x = (7.85 * 1.1 - 5.4 * 0.2) / 13.25
        #expect(simd_length(whole.centerOfMass - [x, 0, 0]) < 1e-12, "\(whole.centerOfMass)")
        #expect(whole.unweighed.isEmpty)
    }

    @Test func aPartWithNoMaterialIsLeftOutAndNamed() throws {
        let whole = try #require(
            CADAssemblyMass([
                part("a", volume: 1e-3, centre: [1, 2, 3], material: "steel"),
                part("loose", volume: 5e-3, centre: [9, 9, 9], material: nil),
            ]))
        #expect(abs(whole.mass - 7.85) < 1e-12 && whole.centerOfMass == [1, 2, 3] && whole.unweighed == ["loose"], "\(whole)")
    }

    @Test func noPartWithAMaterialLeavesNothingToWeigh() {
        #expect(CADAssemblyMass([part("a", volume: 1e-3, centre: .zero, material: nil)]) == nil)
        #expect(CADAssemblyMass([]) == nil)
    }
}

import Testing

@testable import CrucibleCAD

/// What a strength study is made of, checked before any solver sees it; no FreeCAD.
@Suite struct CADStudyTests {
    private let steel = CADMaterial(name: "test steel", youngs: 210e9, poisson: 0.3, density: 7850, yieldStrength: 235e6)
    private let wall = CADRegion(face: "left")
    private let push = CADLoad(region: CADRegion(face: "right"), force: [0, 0, -100])

    @Test func aRegionNamesAFaceOrAnAxisAndNothingElse() {
        #expect(CADRegion(face: "top", near: [1, 2, 3]).problem() == nil)
        #expect(CADRegion(axis: "z", radius: 3.2).problem() == nil)
        #expect(CADRegion().problem()?.contains("face or an axis") == true)
        #expect(CADRegion(face: "top", axis: "z").problem()?.contains("not both") == true)
        #expect(CADRegion(face: "up").problem()?.contains("face must be one of") == true)
        #expect(CADRegion(axis: "w").problem()?.contains("axis must be one of") == true)
        #expect(CADRegion(face: "top", near: [1, 2]).problem()?.contains("near must be a point") == true)
        #expect(CADRegion(face: "top", near: [1, 2, .nan]).problem()?.contains("near must be a point") == true)
        #expect(CADRegion(axis: "z", radius: -1).problem()?.contains("radius must be a positive length") == true)
        #expect(CADRegion(face: "top", radius: 3).problem()?.contains("a face is picked with near") == true)
    }

    @Test func aLoadMayMoveItsFaceByAGivenVectorInstead() {
        #expect(CADLoad(region: wall, displacement: [0, 0, 0.1]).problem() == nil)
        #expect(CADLoad(region: wall, force: [0, 0, 1], displacement: [0, 0, 0.1]).problem()?.contains("only one") == true)
        #expect(CADLoad(region: wall, pressure: 1, displacement: [0, 0, 0.1]).problem()?.contains("only one") == true)
        #expect(CADLoad(region: wall, displacement: [0, 0]).problem()?.contains("[dx, dy, dz]") == true)
        #expect(CADLoad(region: wall, displacement: [0, .nan, 0]).problem()?.contains("[dx, dy, dz]") == true)
        #expect(CADLoad(region: wall, displacement: [0, 0, 0]).problem()?.contains("no size") == true)
        #expect(CADLoad(region: CADRegion(), displacement: [0, 0, 1]).problem()?.contains("face or an axis") == true, "the region's own problem comes through")
    }

    @Test func aLoadIsOneForceOrOnePressureOnARegion() {
        #expect(push.problem() == nil)
        #expect(CADLoad(region: CADRegion(face: "top"), pressure: 1.5).problem() == nil)
        #expect(CADLoad(region: wall).problem()?.contains("a force or a pressure") == true)
        #expect(CADLoad(region: wall, force: [0, 0, 1], pressure: 1).problem()?.contains("not both") == true)
        #expect(CADLoad(region: wall, force: [0, 1]).problem()?.contains("[fx, fy, fz]") == true)
        #expect(CADLoad(region: wall, force: [0, 0, 0]).problem()?.contains("no size") == true)
        #expect(CADLoad(region: wall, force: [0, 0, .infinity]).problem()?.contains("[fx, fy, fz]") == true)
        #expect(CADLoad(region: wall, pressure: 0).problem()?.contains("no size") == true)
        #expect(CADLoad(region: wall, pressure: .nan).problem()?.contains("finite") == true)
        #expect(CADLoad(region: CADRegion(), force: [0, 0, 1]).problem()?.contains("face or an axis") == true, "the region's own problem comes through")
    }

    @Test func aStudyNeedsASupportALoadAndAMeshThatCanBeMade() {
        #expect(CADStudy(material: steel, supports: [wall], loads: [push]).problem() == nil)
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], meshSize: 2).problem() == nil)
        #expect(CADStudy(material: steel, supports: [], loads: [push]).problem()?.contains("support") == true)
        #expect(CADStudy(material: steel, supports: [wall], loads: []).problem()?.contains("load") == true)
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], meshSize: 0).problem()?.contains("mesh size") == true)
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], meshSize: .nan).problem()?.contains("mesh size") == true)
    }

    @Test func gravityIsALoadOfItsOwnAndMustBeAVector() {
        #expect(CADStudy(material: steel, supports: [wall], loads: [], gravity: SIMD3(0, 0, -CADStudy.standardGravity)).problem() == nil)
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], gravity: SIMD3(0, -9.81, 0)).problem() == nil)
        #expect(CADStudy(material: steel, supports: [wall], loads: [], gravity: .zero).problem()?.contains("gravity") == true)
        #expect(CADStudy(material: steel, supports: [wall], loads: [], gravity: SIMD3(0, .nan, 0)).problem()?.contains("gravity") == true)
        #expect(CADStudy(material: steel, supports: [wall], loads: []).problem()?.contains("or gravity") == true)
    }

    @Test func hardeningIsNoneOrMore() {
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], hardening: 0).problem() == nil)
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], hardening: 2e9).problem() == nil)
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], hardening: -1).problem()?.contains("hardening") == true)
        #expect(CADStudy(material: steel, supports: [wall], loads: [push], hardening: .infinity).problem()?.contains("hardening") == true)
    }

    @Test func aProblemSaysWhichSupportOrLoadHasIt() {
        let study = CADStudy(material: steel, supports: [wall, CADRegion()], loads: [push, CADLoad(region: wall)])
        #expect(study.problem()?.hasPrefix("support 2:") == true, "\(study.problem() ?? "")")
        let loads = CADStudy(material: steel, supports: [wall], loads: [push, CADLoad(region: wall)])
        #expect(loads.problem()?.hasPrefix("load 2:") == true, "\(loads.problem() ?? "")")
    }

    @Test func aMaterialThatCannotCarryAnythingIsRefused() {
        #expect(CADStudy(material: CADMaterial(name: "x", youngs: 0, poisson: 0.3, density: 1000, yieldStrength: 1e6), supports: [wall], loads: [push]).problem()?.contains("material") == true)
        #expect(CADStudy(material: CADMaterial(name: "x", youngs: 1e9, poisson: 0.5, density: 1000, yieldStrength: 1e6), supports: [wall], loads: [push]).problem()?.contains("material") == true)
        #expect(CADStudy(material: CADMaterial(name: "x", youngs: 1e9, poisson: 0.3, density: 1000, yieldStrength: 0), supports: [wall], loads: [push]).problem()?.contains("material") == true)
    }

    @Test func theMaterialsAreFoundByNameAndAreSane() {
        #expect(CADMaterials.named("Steel")?.name == CADMaterials.named("steel")?.name)
        #expect(CADMaterials.named("  aluminium ") != nil)
        #expect(CADMaterials.named("unobtainium") == nil)
        #expect(CADMaterials.all.count >= 5)
        #expect(Set(CADMaterials.all.map(\.name)).count == CADMaterials.all.count, "names are one each")
        for material in CADMaterials.all {
            #expect(material.poisson > 0 && material.poisson < 0.5, "\(material.name): Poisson's ratio")
            #expect(material.youngs > 1e9 && material.youngs < 1e12, "\(material.name): Young's modulus in Pa")
            #expect(material.density > 500 && material.density < 20000, "\(material.name): density in kg/m3")
            #expect(material.yieldStrength > 1e7 && material.yieldStrength < 5e9, "\(material.name): yield strength in Pa")
            #expect(CADStudy(material: material, supports: [wall], loads: [push]).problem() == nil, "\(material.name) passes its own check")
        }
    }
}

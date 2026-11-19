import Testing

@testable import CrucibleCAD

/// What a contact study is made of, checked before any solver sees it; no FreeCAD.
@Suite struct CADContactStudyTests {
    private let steel = CADMaterial(name: "test steel", youngs: 210e9, poisson: 0.3, density: 7850, yieldStrength: 235e6)
    private let parts = ["ball", "plate"]
    private let touch = CADContact(between: ["ball", "plate"], friction: 0.2)
    private let held = CADPartRegion(part: "ball", region: CADRegion(face: "top"))
    private let pressing = CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom"), displacement: [0, 0, 0.02]))

    private func study(
        materials: [String: CADMaterial]? = nil, contacts: [CADContact]? = nil, supports: [CADPartRegion]? = nil, loads: [CADPartLoad]? = nil,
        meshSize: Double? = nil, fineSize: Double? = nil
    ) -> CADContactStudy {
        CADContactStudy(
            materials: materials ?? ["ball": steel, "plate": steel], contacts: contacts ?? [touch], supports: supports ?? [held], loads: loads ?? [pressing],
            meshSize: meshSize, fineSize: fineSize)
    }

    @Test func aContactNamesTwoDifferentPartsAFrictionAndAGap() {
        #expect(touch.problem(parts: parts) == nil)
        #expect(CADContact(between: ["ball", "plate"]).problem(parts: parts) == nil, "no friction is the default")
        #expect(CADContact(between: ["ball", "plate"], friction: 0).problem(parts: parts) == nil)
        #expect(CADContact(between: ["ball"]).problem(parts: parts)?.contains("two different parts") == true)
        #expect(CADContact(between: ["ball", "ball"]).problem(parts: parts)?.contains("two different parts") == true)
        #expect(CADContact(between: ["ball", "cup"]).problem(parts: parts)?.contains("the parts are ball, plate") == true)
        #expect(CADContact(between: ["ball", "plate"], friction: -0.1).problem(parts: parts)?.contains("friction") == true)
        #expect(CADContact(between: ["ball", "plate"], friction: .nan).problem(parts: parts)?.contains("friction") == true)
        #expect(CADContact(between: ["ball", "plate"], gap: 0).problem(parts: parts)?.contains("gap") == true)
        #expect(CADContact(between: ["ball", "plate"], gap: .infinity).problem(parts: parts)?.contains("gap") == true)
    }

    @Test func aRiseInStepsNeedsSomeStepsAndALoadThatMovesAFace() {
        func rising(_ steps: Int?, loads: [CADPartLoad]? = nil) -> CADContactStudy {
            var study = study(loads: loads)
            study.increments = steps
            return study
        }
        #expect(rising(nil).problem(parts: parts) == nil, "the loads at full size, once, is the default")
        #expect(rising(2).problem(parts: parts) == nil)
        #expect(rising(100).problem(parts: parts) == nil)
        #expect(rising(1).problem(parts: parts)?.contains("increments must be from 2 to 100") == true)
        #expect(rising(101).problem(parts: parts)?.contains("increments must be from 2 to 100") == true)
        let force = CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom"), force: [0, 0, 100]))
        #expect(rising(8, loads: [force]).problem(parts: parts)?.contains("a load must move one") == true)
        #expect(rising(8, loads: [force, pressing]).problem(parts: parts) == nil, "one load that moves a face is enough")
    }

    @Test func aForceOnAPartOnlyItsContactsHoldIsTheStudysOneLoad() {
        let force = CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom"), force: [0, 0, 1400]))
        let onBall = CADPartLoad(part: "ball", load: CADLoad(region: CADRegion(face: "top"), force: [10, 0, 0]))
        #expect(study(loads: [force]).problem(parts: parts) == nil)
        #expect(study(loads: [force]).press == force, "nothing but the ball holds the plate: its face is moved until it bears the force")
        #expect(study(loads: [force, onBall]).problem(parts: parts)?.contains("plate is held by nothing but its contacts") == true)
        #expect(study(loads: [onBall]).press == nil, "the ball is supported: the force goes to the solver as it is")
        #expect(study(loads: [force, pressing]).problem(parts: parts) == nil, "a load that moves the plate's face holds it")
        #expect(study(loads: [force, pressing]).press == nil)
        let apart = study(materials: ["ball": steel, "plate": steel, "cup": steel], loads: [CADPartLoad(part: "cup", load: force.load)])
        #expect(apart.problem(parts: parts + ["cup"])?.contains("cup is held by nothing") == true, "no support, no contact")
    }

    @Test func aStudyNeedsMaterialsContactsSupportsAndLoads() {
        #expect(study().problem(parts: parts) == nil)
        #expect(study(materials: ["ball": steel]).problem(parts: parts) == "part plate has no material")
        #expect(study(contacts: []).problem(parts: parts)?.contains("at least one contact") == true)
        #expect(study(supports: []).problem(parts: parts)?.contains("at least one support") == true)
        #expect(study(loads: []).problem(parts: parts)?.contains("at least one load") == true)
        #expect(study(materials: ["ball": steel, "plate": CADMaterial(name: "none", youngs: 0, poisson: 0.3, density: 1, yieldStrength: 1)]).problem(parts: parts)?.hasPrefix("plate:") == true)
    }

    @Test func aProblemSaysWhichContactSupportOrLoadHasIt() {
        #expect(study(contacts: [touch, CADContact(between: ["ball", "cup"])]).problem(parts: parts)?.hasPrefix("contact 2: ") == true)
        #expect(study(supports: [CADPartRegion(part: "cup", region: CADRegion(face: "top"))]).problem(parts: parts)?.hasPrefix("support 1: cup is no part") == true)
        #expect(study(supports: [held, CADPartRegion(part: "ball", region: CADRegion())]).problem(parts: parts)?.hasPrefix("support 2: ") == true)
        #expect(study(loads: [CADPartLoad(part: "cup", load: CADLoad(region: CADRegion(face: "bottom"), displacement: [0, 0, 1]))]).problem(parts: parts)?.hasPrefix("load 1: cup is no part") == true)
        #expect(study(loads: [pressing, CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom")))]).problem(parts: parts)?.hasPrefix("load 2: ") == true)
    }

    @Test func theMeshSizesArePositiveLengths() {
        #expect(study(meshSize: 2, fineSize: 0.2).problem(parts: parts) == nil)
        #expect(study(meshSize: 0).problem(parts: parts)?.contains("mesh size") == true)
        #expect(study(meshSize: .nan).problem(parts: parts)?.contains("mesh size") == true)
        #expect(study(fineSize: -1).problem(parts: parts)?.contains("fine size") == true)
        #expect(study(fineSize: .infinity).problem(parts: parts)?.contains("fine size") == true)
    }

    @Test func theRadiusOfAContactIsThatOfTheCircleOfItsArea() {
        let contact = CADContactResult.Contact(between: ["a", "b"], normalForce: 1, shearForce: 0, area: .pi * 4e-6, maxPressure: 1, pressureAt: .zero)
        #expect(abs(contact.radius - 2e-3) < 1e-15)
    }
}

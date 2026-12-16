import CrucibleCore
import CrucibleFlow
import Foundation
import Testing

@testable import CrucibleUI

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A strength study as the window sets it, and the answer in words; none of it needs the engine.
@MainActor @Suite struct StrengthDraftTests {
    @Test func aNewDraftIsAnExampleThatMakesAStudy() throws {
        let draft = StrengthModel.Draft()
        let study = try draft.study().get()
        #expect(study.material.name == "steel")
        #expect(study.supports == [CADRegion(face: "left")])
        #expect(study.loads == [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -100])])
    }

    @Test func aPressureAndAnyPlaceMakeTheStudy() throws {
        var draft = StrengthModel.Draft()
        draft.material = "aluminium"
        draft.supports = [.init(place: .holeZ), .init(place: .bottom)]
        draft.loads = [.init(place: .holeX, isPressure: true, force: [0, 0, 0], pressure: 5)]
        let study = try draft.study().get()
        #expect(study.material.name == "aluminium")
        #expect(study.supports == [CADRegion(axis: "z"), CADRegion(face: "bottom")])
        #expect(study.loads == [CADLoad(region: CADRegion(axis: "x"), pressure: 5)])
    }

    @Test func aStudyThatIsNotWholeIsRefusedInTheWordsOfTheEngine() {
        var none = StrengthModel.Draft()
        none.supports = []
        #expect(refusal(none)?.contains("support") == true, "\(refusal(none) ?? "none")")
        var noForce = StrengthModel.Draft()
        noForce.loads = [.init(place: .right, force: [0, 0, 0])]
        #expect(refusal(noForce)?.contains("no size") == true, "\(refusal(noForce) ?? "none")")
        var odd = StrengthModel.Draft()
        odd.material = "unobtainium"
        #expect(refusal(odd)?.contains("unobtainium") == true, "\(refusal(odd) ?? "none")")
    }

    @Test func aControlThatOutlivesItsRowChangesNothing() {
        var draft = StrengthModel.Draft()
        let before = draft
        draft.changeLoad(3) { $0.isPressure = true }
        draft.changeSupport(1) { $0.place = .top }
        draft.removeLoad(2)
        draft.removeSupport(5)
        draft.removeLoad(-1)
        #expect(draft == before)
        draft.changeLoad(0) { $0.place = .top }
        draft.removeSupport(0)
        #expect(draft.loads[0].place == .top && draft.supports.isEmpty)
    }

    private func refusal(_ draft: StrengthModel.Draft) -> String? {
        if case .failure(let refusal) = draft.study() { return refusal.message }
        return nil
    }

    @Test func everyPlaceNamesARegionTheEngineKnowsAndEveryMaterialHasATitle() {
        for place in StrengthModel.Place.allCases { #expect(place.region.problem() == nil, "\(place)") }
        #expect(Set(StrengthModel.Place.allCases.map(\.title)).count == StrengthModel.Place.allCases.count)
        for material in CADMaterials.all { #expect(StrengthModel.title(of: material.name) != material.name, "\(material.name)") }
    }
}

/// The answer in words, for the three things a study can say.
@Suite struct StrengthSummaryTests {
    private func stress(raw: Double, away: Double, yield: Double) -> CADStress {
        CADStress(
            maxVonMises: raw, vonMisesAt: [0, 0, 0], vonMisesFromSupport: 0.002, maxVonMisesAway: away, vonMisesAwayAt: [0.01, 0, 0],
            maxDisplacement: 1.9e-4, displacementAt: [0.1, 0, 0], displacement: [0, 0, -1.9e-4], safetyFactor: yield / raw,
            safetyFactorAway: yield / away, volume: 1e-5, mass: 0.0785, nodes: 5000, elements: 3500, meshSize: 2.5, seconds: 1.2)
    }

    private let steel = CADMaterial(name: "steel", youngs: 210e9, poisson: 0.3, density: 7850, yieldStrength: 235e6)

    @Test func aPartThatHoldsSaysSoWithItsSafetyFactor() {
        let held = stress(raw: 59.4e6, away: 56.7e6, yield: 235e6)
        #expect(held.verdict == .holds)
        #expect(StrengthSummary.headline(held).hasPrefix("Держит: запас 3,9"), "\(StrengthSummary.headline(held))")
    }

    @Test func aPartThatYieldsOnlyAtASupportIsJudgedAwayFromIt() {
        let support = stress(raw: 139e6, away: 102.5e6, yield: 120e6)
        #expect(support.verdict == .yieldsOnlyAtASupport)
        #expect(StrengthSummary.headline(support).hasPrefix("Течёт только у опоры"), "\(StrengthSummary.headline(support))")
        #expect(StrengthSummary.headline(support).hasSuffix("запас 1,17"), "\(StrengthSummary.headline(support))")
        let lines = StrengthSummary.details(support, material: CADMaterial(name: "soft", youngs: 210e9, poisson: 0.3, density: 7850, yieldStrength: 120e6))
        #expect(lines.first?.contains("у жёсткой опоры") == true && lines.first?.contains("139") == true, "\(lines)")
    }

    @Test func aPartThatYieldsAwayFromTheSupportsDoesNotHold() {
        let over = stress(raw: 417e6, away: 307e6, yield: 276e6)
        #expect(over.verdict == .yields)
        #expect(StrengthSummary.headline(over).hasPrefix("Не держит: запас 0,89"), "\(StrengthSummary.headline(over))")
    }

    @Test func theNumbersBehindItAreOneLineEach() {
        let held = stress(raw: 56.7e6, away: 56.7e6, yield: 235e6)
        let lines = StrengthSummary.details(held, material: steel)
        #expect(lines.count == 4, "no line about a peak at a support when there is none: \(lines)")
        #expect(lines[0].contains("56,7 МПа") && lines[0].contains("235 МПа"), "\(lines[0])")
        #expect(lines[1].contains("0,19"), "\(lines[1])")
        #expect(lines[2] == "Масса 78,5 г", "\(lines[2])")
        #expect(lines[3].contains("3500 элементов") || lines[3].contains("3 500 элементов") || lines[3].contains("3\u{202F}500 элементов"), "\(lines[3])")
    }
}

/// A beam 100 x 10 x 10 mm in a wind tunnel, and the model that asks about it.
@MainActor private struct Rig {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let strength: StrengthModel
    let tree: FeatureTreeModel

    init() throws {
        strength = StrengthModel(store: store, builder: builder)
        tree = FeatureTreeModel(store: store, builder: builder)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        let part = try CADPart.new(
            "beam", name: "Балка", parent: "tunnel", parameters: [], recipe: CADPartRecipe(features: [.box("body", size: [100, 10, 10])]),
            values: ["z": .number(0.5)])
        try store.apply(part, origin: .cli)
    }
}

/// The material of a study: the part's own until the study is set by hand.
@MainActor @Suite struct StrengthMaterialDefaultTests {
    @Test func aStudyStartsWithTheMaterialOfThePartAndKeepsWhatWasSetByHandAfterwards() throws {
        let rig = try Rig()
        #expect(rig.strength.draft(of: "beam").material == "steel", "a part with no material starts as the example, in steel")
        try rig.store.apply(.set("beam", "material", .choice("titanium")), origin: .user)
        #expect(rig.strength.draft(of: "beam").material == "titanium")
        rig.strength.update("beam") { $0.material = "aluminium" }
        try rig.store.apply(.set("beam", "material", .choice("ABS")), origin: .user)
        #expect(rig.strength.draft(of: "beam").material == "aluminium", "a study set by hand is not moved from under the hand")
    }
}

/// The study run on a part; FreeCAD builds the solid and CalculiX solves it, so the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct StrengthModelTests {
    @Test func theExampleStudyOfABeamIsSolvedAndTheModelIsNotChanged() async throws {
        let rig = try Rig()
        let before = rig.store.graph
        await rig.strength.run("beam")
        guard case .answered(let stress, let material)? = rig.strength.outcome(of: "beam") else {
            Issue.record("no answer: \(String(describing: rig.strength.outcome(of: "beam")))")
            return
        }
        #expect(stress.verdict == .holds && material.name == "steel")
        #expect(abs(stress.maxDisplacement - 0.1905e-3) < 0.006e-3, "\(stress.maxDisplacement * 1000) mm")
        #expect(rig.strength.busy == nil && rig.store.graph == before)
        await rig.builder.stop()
    }

    @Test func changingTheStudyForgetsTheAnswerToTheOldOne() async throws {
        let rig = try Rig()
        await rig.strength.run("beam")
        #expect(rig.strength.outcome(of: "beam") != nil)
        rig.strength.update("beam") { $0.material = "titanium" }
        #expect(rig.strength.outcome(of: "beam") == nil)
        #expect(rig.strength.draft(of: "beam").material == "titanium" && rig.strength.draft(of: "other").material == "steel", "a study belongs to its part")
        await rig.builder.stop()
    }

    @Test func aStudyTheEngineCannotMeetIsAnsweredWithWhyAndAnIncompleteOneNeverReachesIt() async throws {
        let rig = try Rig()
        rig.strength.update("beam") { $0.supports = [.init(place: .holeZ)] }
        await rig.strength.run("beam")
        guard case .refused(let why)? = rig.strength.outcome(of: "beam") else {
            Issue.record("a beam has no hole: \(String(describing: rig.strength.outcome(of: "beam")))")
            return
        }
        #expect(why.contains("hole or shaft"), "\(why)")
        rig.strength.update("beam") { $0.supports = [] }
        await rig.strength.run("beam")
        guard case .refused(let incomplete)? = rig.strength.outcome(of: "beam") else {
            Issue.record("no support: \(String(describing: rig.strength.outcome(of: "beam")))")
            return
        }
        #expect(incomplete.contains("support"), "\(incomplete)")
        await rig.builder.stop()
    }

    @Test func aStudyChangedWhileTheSolverWorksIsNotGivenTheAnswerToTheOldOne() async throws {
        let rig = try Rig()
        let solving = Task { await rig.strength.run("beam") }
        while rig.strength.busy == nil { await Task.yield() }
        rig.strength.update("beam") { $0.material = "titanium" }
        await solving.value
        #expect(rig.strength.outcome(of: "beam") == nil && rig.strength.busy == nil)
        await rig.builder.stop()
    }

    @Test func anAnswerGoesWhenThePartIsEditedAndStaysWhenItIsOnlyMoved() async throws {
        let rig = try Rig()
        await rig.strength.run("beam")
        #expect(rig.strength.outcome(of: "beam") != nil)
        try rig.store.apply(.set("beam", "z", .number(1.5)), origin: .user)
        #expect(rig.strength.outcome(of: "beam") != nil, "the same solid in another place is the same answer")
        let deeper = try CADPart.text(of: CADPartRecipe(features: [.box("body", size: [100, 10, 20])]))
        try rig.store.apply(.set("beam", "recipe", .text(deeper)), origin: .user)
        #expect(rig.strength.outcome(of: "beam") == nil, "an answer about the old solid is not shown next to the new one")
        await rig.strength.run("beam")
        guard case .answered(let stress, _)? = rig.strength.outcome(of: "beam") else {
            Issue.record("no answer for the deeper beam: \(String(describing: rig.strength.outcome(of: "beam")))")
            return
        }
        // Twice as deep along the load: a bending stiffness eight times larger, the shear of a short beam adds a little.
        #expect((0.1905e-3 / 12...0.1905e-3 / 5).contains(stress.maxDisplacement), "\(stress.maxDisplacement * 1000) mm")
        await rig.builder.stop()
    }

    @Test func theAnswerOfARunHasTheFieldOfItsStressAndAPlotIsLoadedFromItOnThePartsMesh() async throws {
        let rig = try Rig()
        await rig.strength.run("beam")
        guard case .answered(let stress, _)? = rig.strength.outcome(of: "beam"), let field = stress.fieldFile else {
            Issue.record("no field: \(String(describing: rig.strength.outcome(of: "beam")))")
            return
        }
        let plot = StressPlotModel(limit: 235)
        await rig.strength.loadPlot(plot, of: "beam", field: field, meshSize: stress.meshSize)
        guard case .ready = plot.state else {
            Issue.record("\(plot.state)")
            return
        }
        await rig.builder.stop()
    }

    @Test func theInspectorHasASectionForTheStudyWithItsAnswer() async throws {
        let rig = try Rig()
        await rig.strength.run("beam")
        func inspector(_ strength: StrengthModel?) throws -> Int {
            let view = InspectorView(
                model: InspectorModel(store: rig.store), component: "beam", level: .engineer, highlight: nil, features: rig.tree, strength: strength)
            return try hostedSnapshot(view.background(.white), size: CGSize(width: 340, height: 1100), name: "inspector-strength").darkPixels
        }
        let without = try inspector(nil)
        let with = try inspector(rig.strength)
        #expect(with > without + 2500, "the section adds its controls and its answer: \(without) -> \(with) dark pixels")
        let panel = StrengthView(model: rig.strength, part: "beam").padding(12).background(.white)
        let alone = try hostedSnapshot(panel, size: CGSize(width: 340, height: 620), name: "strength-panel")
        #expect(alone.darkPixels > 1500, "\(alone.darkPixels)")
        await rig.builder.stop()
    }
}

import CrucibleCore
import CrucibleFlow
import Foundation
import Testing

@testable import CrucibleUI

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A heat study as the window sets it; none of it needs the engine.
@MainActor @Suite struct HeatDraftTests {
    @Test func aNewDraftIsAnExampleThatMakesAStudy() throws {
        let study = try HeatModel.Draft().study().get()
        #expect(study.material.name == "steel")
        #expect(study.held == [CADHeldTemperature(region: CADRegion(face: "left"), kelvin: 373.15)])
        #expect(study.convection == [CADConvection(coefficient: 10, ambient: 293.15)])
        #expect(study.inflows.isEmpty && study.power == nil && study.supports.isEmpty)
    }

    @Test func everyKindOfHeatAndASupportMakeTheStudy() throws {
        var draft = HeatModel.Draft()
        draft.material = "aluminium"
        draft.held = [.init(place: .bottom, celsius: -20)]
        draft.inflows = [.init(place: .top, watts: 50), .init(place: .holeZ, watts: -5)]
        draft.coefficient = 25
        draft.ambient = 30
        draft.power = 12
        draft.supports = [.left]
        let study = try draft.study().get()
        #expect(study.material.name == "aluminium")
        #expect(study.held.map(\.region) == [CADRegion(face: "bottom")] && abs(study.held[0].kelvin - 253.15) < 1e-9)
        #expect(study.inflows == [CADHeatInflow(region: CADRegion(face: "top"), watts: 50), CADHeatInflow(region: CADRegion(axis: "z"), watts: -5)])
        #expect(study.convection == [CADConvection(coefficient: 25, ambient: 303.15)])
        #expect(study.power == 12 && study.supports == [CADRegion(face: "left")])
    }

    @Test func airThatIsOffLeavesNoConvectionAndPowerOfZeroIsNone() throws {
        var draft = HeatModel.Draft()
        draft.airOn = false
        draft.power = 0
        let study = try draft.study().get()
        #expect(study.convection.isEmpty && study.power == nil)
    }

    private func refusal(_ draft: HeatModel.Draft) -> String? {
        if case .failure(let refusal) = draft.study() { return refusal.message }
        return nil
    }

    @Test func aStudyThatIsNotWholeIsRefusedInTheWordsOfTheEngine() {
        var noWayOut = HeatModel.Draft()
        (noWayOut.held, noWayOut.airOn) = ([], false)
        #expect(refusal(noWayOut)?.contains("no way out") == true, "\(refusal(noWayOut) ?? "none")")
        var odd = HeatModel.Draft()
        odd.material = "unobtainium"
        #expect(refusal(odd)?.contains("unobtainium") == true, "\(refusal(odd) ?? "none")")
        var cold = HeatModel.Draft()
        cold.held = [.init(place: .left, celsius: -300)]
        #expect(refusal(cold)?.contains("absolute zero") == true, "\(refusal(cold) ?? "none")")
        var zero = HeatModel.Draft()
        zero.inflows = [.init(place: .top, watts: 0)]
        #expect(refusal(zero)?.contains("watts other than 0") == true, "\(refusal(zero) ?? "none")")
    }

    @Test func aControlThatOutlivesItsRowChangesNothing() {
        var draft = HeatModel.Draft()
        let before = draft
        draft.changeHeld(3) { $0.celsius = 5 }
        draft.changeInflow(0) { $0.watts = 5 }
        draft.changeSupport(2, to: .top)
        draft.removeHeld(4)
        draft.removeInflow(0)
        draft.removeSupport(-1)
        #expect(draft == before)
        draft.changeHeld(0) { $0.celsius = 5 }
        draft.removeHeld(0)
        #expect(draft.held.isEmpty)
    }
}

/// The answer in words, for the things a heat study can say.
@Suite struct HeatSummaryTests {
    private func stress(raw: Double, away: Double, yield: Double) -> CADStress {
        CADStress(
            maxVonMises: raw, vonMisesAt: [0, 0, 0], vonMisesFromSupport: 0.002, maxVonMisesAway: away, vonMisesAwayAt: [0.01, 0, 0],
            maxDisplacement: 1.9e-4, displacementAt: [0.1, 0, 0], displacement: [0, 0, -1.9e-4], safetyFactor: yield / raw,
            safetyFactorAway: yield / away, volume: 1e-5, mass: 0.0785, nodes: 5000, elements: 3500, meshSize: 2.5, seconds: 1.2)
    }

    private let steel = CADMaterial(name: "steel", youngs: 210e9, poisson: 0.3, density: 7850, yieldStrength: 235e6)

    private func heat(stress: CADStress? = nil, hot: CADHeat.HotSafety? = nil, beyond: Bool = false) -> CADHeat {
        CADHeat(
            hottest: 373.15, hottestAt: [0, 0.005, 0.005], coldest: 343.15, coldestAt: [0.1, 0.005, 0.005], probes: [], stress: stress, hotSafety: hot,
            beyondHotTable: beyond, nodes: 4000, elements: 2600, meshSize: 2.5, seconds: 3.4)
    }

    @Test func aFreePartSaysItsTemperaturesAndThatNothingHoldsIt() {
        let free = heat()
        #expect(HeatSummary.headline(free) == "От 70 до 100 °C", "\(HeatSummary.headline(free))")
        #expect(HeatSummary.verdict(free) == nil)
        let lines = HeatSummary.details(free, material: steel)
        #expect(lines[0] == "Горячее всего 100 °C в точке (0; 5; 5) мм" && lines[1] == "Холоднее всего 70 °C в точке (100; 5; 5) мм", "\(lines)")
        #expect(lines.count == 4 && lines[2].hasPrefix("Опор нет"), "\(lines)")
        #expect(lines[3].hasPrefix("Сетка: 2") && lines[3].contains("600 элементов") && lines[3].hasSuffix("3,4 с"), "\(lines[3])")
    }

    @Test func aHeldPartIsJudgedAtEachPointByTheYieldItsMaterialKeepsThere() {
        let held = stress(raw: 59.4e6, away: 56.7e6, yield: 235e6)
        let ok = HeatSummary.verdict(heat(stress: held, hot: .init(factor: 1.8, at: [0.05, 0, 0], kelvin: 450, share: 0.72, vonMises: 80e6)))
        #expect(ok?.level == .holds && ok?.text.contains("запас 1,8") == true && ok?.text.contains("177 °C") == true && ok?.text.contains("72 %") == true, "\(String(describing: ok))")
        let bad = HeatSummary.verdict(heat(stress: held, hot: .init(factor: 0.7, at: [0.05, 0, 0], kelvin: 650, share: 0.3, vonMises: 80e6)))
        #expect(bad?.level == .yields && bad?.text.hasPrefix("Течёт там, где горячо") == true, "\(String(describing: bad))")
        let past = HeatSummary.verdict(heat(stress: held, beyond: true))
        #expect(past?.level == .caution && past?.text.hasPrefix("Нет вердикта") == true, "\(String(describing: past))")
    }

    @Test func aHeldPartOfAMaterialWithNoHotTableIsJudgedAtRoomTemperatureAndSaysSo() {
        let verdict = HeatSummary.verdict(heat(stress: stress(raw: 59.4e6, away: 56.7e6, yield: 235e6)))
        #expect(verdict?.level == .holds && verdict?.text.hasPrefix("Держит: запас 3,9") == true && verdict?.text.contains("комнатной") == true, "\(String(describing: verdict))")
        let yields = HeatSummary.verdict(heat(stress: stress(raw: 417e6, away: 307e6, yield: 276e6)))
        #expect(yields?.level == .yields)
        let lines = HeatSummary.details(heat(stress: stress(raw: 59.4e6, away: 56.7e6, yield: 235e6)), material: steel)
        #expect(lines.count == 7 && lines.last?.hasPrefix("Сетка: 2") == true, "\(lines)")
    }
}

/// A beam 100 x 10 x 10 mm in a wind tunnel, and the model that asks about it.
@MainActor private struct Rig {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let heat: HeatModel
    let tree: FeatureTreeModel

    init() throws {
        heat = HeatModel(store: store, builder: builder)
        tree = FeatureTreeModel(store: store, builder: builder)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        let part = try CADPart.new(
            "beam", name: "Балка", parent: "tunnel", parameters: [], recipe: CADPartRecipe(features: [.box("body", size: [100, 10, 10])]),
            values: ["z": .number(0.5)])
        try store.apply(part, origin: .cli)
    }
}

/// The study run on a part; FreeCAD builds the solid and CalculiX solves it, so the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct HeatModelTests {
    @Test func theExampleStudyOfABeamIsSolvedAndTheModelIsNotChanged() async throws {
        let rig = try Rig()
        let before = rig.store.graph
        await rig.heat.run("beam")
        guard case .answered(let heat, let material)? = rig.heat.outcome(of: "beam") else {
            Issue.record("no answer: \(String(describing: rig.heat.outcome(of: "beam")))")
            return
        }
        // One end at 100 °C, the sides in 20 °C air at 10 W/(m² K): a fin of m L = 0.89, whose far end stands about 76 °C.
        #expect(abs(heat.hottest - 373.15) < 0.5 && (343...353).contains(heat.coldest) && material.name == "steel", "\(heat.hottest) \(heat.coldest)")
        #expect(heat.stress == nil && rig.heat.busy == nil && rig.store.graph == before)
        await rig.builder.stop()
    }

    @Test func changingTheStudyForgetsTheAnswerToTheOldOneAndAStudyBelongsToItsPart() async throws {
        let rig = try Rig()
        await rig.heat.run("beam")
        #expect(rig.heat.outcome(of: "beam") != nil)
        rig.heat.update("beam") { $0.material = "aluminium" }
        #expect(rig.heat.outcome(of: "beam") == nil)
        #expect(rig.heat.draft(of: "beam").material == "aluminium" && rig.heat.draft(of: "other").material == "steel")
        await rig.builder.stop()
    }

    @Test func aStudyWithNoWayForTheHeatOutIsRefusedBeforeTheEngineIsAsked() async throws {
        let rig = try Rig()
        rig.heat.update("beam") { ($0.held, $0.airOn) = ([], false) }
        await rig.heat.run("beam")
        guard case .refused(let why)? = rig.heat.outcome(of: "beam") else {
            Issue.record("\(String(describing: rig.heat.outcome(of: "beam")))")
            return
        }
        #expect(why.contains("no way out"), "\(why)")
        await rig.builder.stop()
    }

    @Test func aHeldBeamGivesTheStressOfItsGrowthAndAStudyChangedWhileItWorksIsDropped() async throws {
        let rig = try Rig()
        rig.heat.update("beam") { $0.supports = [.left] }
        let solving = Task { await rig.heat.run("beam") }
        while rig.heat.busy == nil { await Task.yield() }
        rig.heat.update("beam") { $0.material = "titanium" }
        await solving.value
        #expect(rig.heat.outcome(of: "beam") == nil && rig.heat.busy == nil)
        rig.heat.update("beam") { $0.material = "steel" }
        await rig.heat.run("beam")
        guard case .answered(let heat, _)? = rig.heat.outcome(of: "beam") else {
            Issue.record("\(String(describing: rig.heat.outcome(of: "beam")))")
            return
        }
        #expect(heat.stress != nil && HeatSummary.verdict(heat) != nil)
        await rig.builder.stop()
    }

    @Test func theInspectorHasASectionForTheStudyWithItsAnswer() async throws {
        let rig = try Rig()
        await rig.heat.run("beam")
        func inspector(_ heat: HeatModel?) throws -> Int {
            let view = InspectorView(
                model: InspectorModel(store: rig.store), component: "beam", level: .engineer, highlight: nil, features: rig.tree, heat: heat)
            return try hostedSnapshot(view.background(.white), size: CGSize(width: 340, height: 1500), name: "inspector-heat").darkPixels
        }
        let without = try inspector(nil)
        let with = try inspector(rig.heat)
        #expect(with > without + 2500, "the section adds its controls and its answer: \(without) -> \(with) dark pixels")
        let panel = HeatView(model: rig.heat, part: "beam").padding(12).background(.white)
        let alone = try hostedSnapshot(panel, size: CGSize(width: 340, height: 760), name: "heat-panel")
        #expect(alone.darkPixels > 1500, "\(alone.darkPixels)")
        await rig.builder.stop()
    }
}

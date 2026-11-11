import CoreGraphics
import CrucibleCore
import CrucibleFlow
import Foundation
import Testing

@testable import CrucibleCAD
@testable import CrucibleGeometry
@testable import CrucibleUI

private let engineIsThere = CADEngine.isAvailable()

/// An open tray 40 × 30 × 20 mm, its walls `wall` thick: a block hollowed from the top.
private func trayFeatures(wall: CADValue = 1.5) -> [CADFeature] {
    [.box("block", size: [40, 30, 20]), .shell("cup", base: "block", distance: wall, faces: ["top"])]
}

/// The tray in a wind tunnel, and the model that checks it for printing.
@MainActor private struct Rig {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let printing: PrintModel

    init(steps: [CADFeature] = trayFeatures()) throws {
        printing = PrintModel(store: store, builder: builder)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        try store.apply(
            CADPart.new(
                "tray", name: "Лоток", parent: "tunnel", parameters: [], recipe: CADPartRecipe(features: steps), values: ["z": .number(0.5)]),
            origin: .cli)
    }

    func report() -> PrintCheck.Report? {
        guard case .checked(let report)? = printing.outcome(of: "tray") else { return nil }
        return report
    }
}

/// The limits and the way up each part keeps, and what the window says of a check; none of it needs the engine.
@MainActor @Suite struct PrintChoiceTests {
    /// A check of a part 20 mm tall one way and 30 mm the others, as the engine would list it: least overhang first, of equal the lower.
    private func report(thin: Double, surface: Double = 7568e-6, overhang: [PrintUp: Double] = [:], limit: Double = 0.0012) -> PrintCheck.Report {
        PrintCheck.Report(
            surface: surface,
            walls: PrintCheck.Walls(limit: limit, thinnest: 0.0015, at: .zero, thinArea: thin),
            orientations: PrintUp.all.map { PrintCheck.Overhang(up: $0, angle: 45, area: overhang[$0] ?? 0, height: $0.axis == .z ? 0.02 : 0.03) }
                .sorted { ($0.area, $0.height) < ($1.area, $1.height) })
    }

    @Test func aPartStartsWithTheUsualLimitsAndTheTopUpAndEachPartKeepsItsOwn() {
        let model = PrintModel(store: ProjectStore(registry: FlowKinds.registry), builder: nil)
        #expect(model.minWall(of: "a") == 1.2 && model.angle(of: "a") == 45 && model.up(of: "a") == PrintUp(.z))
        model.setMinWall(0.8, of: "a")
        model.setAngle(55, of: "a")
        model.setUp(PrintUp(.x, positive: false), of: "a")
        #expect(model.minWall(of: "a") == 0.8 && model.angle(of: "a") == 55 && model.up(of: "a") == PrintUp(.x, positive: false))
        #expect(model.minWall(of: "b") == 1.2 && model.angle(of: "b") == 45 && model.up(of: "b") == PrintUp(.z), "another part is as it was")
    }

    @Test func whatIsNotANumberIsNotTaken() {
        let model = PrintModel(store: ProjectStore(registry: FlowKinds.registry), builder: nil)
        model.setMinWall(.nan, of: "a")
        model.setMinWall(.infinity, of: "a")
        model.setAngle(.nan, of: "a")
        #expect(model.minWall(of: "a") == 1.2 && model.angle(of: "a") == 45)
    }

    @Test func withoutTheEngineNothingIsCheckedAndNothingHappens() async throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        let model = PrintModel(store: store, builder: nil)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        try store.apply(
            CADPart.new("tray", name: "Лоток", parent: "tunnel", parameters: [], recipe: CADPartRecipe(features: trayFeatures())), origin: .cli)
        #expect(!model.canRun)
        await model.run("tray")
        #expect(model.outcome(of: "tray") == nil && model.busy == nil)
    }

    @Test func aLimitOutOfRangeIsRefusedInTheWordsOfTheWindowBeforeTheEngineIsAsked() async throws {
        let rig = try Rig()
        for wall in [0.0, -1.0] {
            rig.printing.setMinWall(wall, of: "tray")
            await rig.printing.run("tray")
            #expect(rig.printing.outcome(of: "tray") == .refused("Предел стенки — число мм больше 0"), "\(wall)")
        }
        rig.printing.setMinWall(1.2, of: "tray")
        for angle in [0.0, 90.0, 120.0] {
            rig.printing.setAngle(angle, of: "tray")
            await rig.printing.run("tray")
            #expect(rig.printing.outcome(of: "tray") == .refused("Угол нависания — число градусов, больше 0 и меньше 90"), "\(angle)")
        }
        rig.printing.setAngle(50, of: "tray")
        #expect(rig.printing.outcome(of: "tray") == nil, "a new limit is a new question")
    }

    @Test func aCheckWithNothingWrongSaysSoInTwoLines() {
        #expect(
            PrintModel.lines(of: report(thin: 0), up: PrintUp(.z)) == [
                "Стенки не тоньше 1.2 мм: самая тонкая 1.5 мм", "+z вверх: ничего не нависает круче 45°",
            ])
    }

    @Test func aCheckWithThinWallsAndAnOverhangSaysWhereAndWhichWayIsBetter() {
        let found = report(thin: 7367e-6, overhang: [PrintUp(.z, positive: false): 999e-6], limit: 0.002)
        #expect(
            PrintModel.lines(of: found, up: PrintUp(.z, positive: false)) == [
                "Тонко: самая тонкая стенка 1.5 мм, меньше 2 мм — на 7367 мм² (97 % поверхности)",
                "-z вверх: нависает 999 мм² (13 %), нужны опоры",
                "Лучше +z вверх: без опор, высота 20 мм",
            ])
    }

    @Test func aLimitTooBigForDigitsIsStillWritten() {
        let lines = PrintModel.lines(of: report(thin: 7367e-6, limit: 1e297), up: PrintUp(.z))
        #expect(lines.first?.contains("e+") == true, "\(lines)")
    }

    @Test func aBodyThatIsNotClosedIsRefusedInRussianWithTheCounts() {
        let text = CADMessage.describe(PrintCheck.Failure.notClosed(openEdges: 4, sharedEdges: 2))
        #expect(text.contains("не замкнуто") && text.contains("открытых рёбер: 4") && text.contains("2"), "\(text)")
    }

    @Test func theBetterWayIsNotNamedWhenTheChosenOneIsTheBest() {
        let lines = PrintModel.lines(of: report(thin: 0, overhang: [PrintUp(.z, positive: false): 999e-6]), up: PrintUp(.z))
        #expect(lines.count == 2, "\(lines)")
    }
}

/// A part checked for printing from the window; FreeCAD builds it, so the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct PrintModelTests {
    @Test func aPartIsCheckedAsItStandsAndTheModelIsNotChanged() async throws {
        let rig = try Rig()
        let before = rig.store.graph
        await rig.printing.run("tray")
        let report = try #require(rig.report(), "\(String(describing: rig.printing.outcome(of: "tray")))")
        #expect(abs(report.walls.thinnest - 0.0015) < 1e-5, "\(report.walls)")
        #expect(report.walls.thinArea == 0 && report.orientations.count == 6)
        #expect(report.orientations.first?.up == PrintUp(.z) && report.orientations.first?.area == 0, "open side up: nothing hangs over")
        #expect(rig.printing.busy == nil && rig.store.graph == before)
        await rig.builder.stop()
    }

    @Test func anotherLimitForgetsTheCheckAndAnotherWayUpKeepsIt() async throws {
        let rig = try Rig()
        await rig.printing.run("tray")
        rig.printing.setMinWall(1.2, of: "tray")
        rig.printing.setAngle(45, of: "tray")
        #expect(rig.report() != nil, "the same limits are the same question")
        rig.printing.setUp(PrintUp(.z, positive: false), of: "tray")
        #expect(rig.report() != nil && rig.printing.up(of: "tray") == PrintUp(.z, positive: false), "all six ways up were measured")
        rig.printing.setMinWall(2, of: "tray")
        #expect(rig.printing.outcome(of: "tray") == nil)
        await rig.printing.run("tray")
        let report = try #require(rig.report())
        #expect(report.walls.limit == 0.002 && report.walls.thinArea > 0, "1.5 mm walls are thin for a limit of 2 mm: \(report.walls)")
        await rig.builder.stop()
    }

    @Test func aCheckGoesWhenThePartIsEditedAndStaysWhenItIsRenamedOrMoved() async throws {
        let rig = try Rig()
        await rig.printing.run("tray")
        try rig.store.apply(.set("tray", "z", .number(1.5)), origin: .user)
        try rig.store.apply(.rename("tray", "Поддон"), origin: .user)
        #expect(rig.report() != nil, "the same solid in another place, under another name, is the same check")
        let thicker = try CADPart.text(of: CADPartRecipe(features: trayFeatures(wall: 3)))
        try rig.store.apply(.set("tray", "recipe", .text(thicker)), origin: .user)
        #expect(rig.printing.outcome(of: "tray") == nil, "a check of the old solid is not shown")
        await rig.printing.run("tray")
        let report = try #require(rig.report())
        #expect(abs(report.walls.thinnest - 0.003) < 1e-5, "\(report.walls)")
        await rig.builder.stop()
    }

    @Test func aLimitChangedWhileTheEngineWorksIsNotGivenTheCheckOfTheOldOne() async throws {
        let rig = try Rig()
        let check = Task { await rig.printing.run("tray") }
        while rig.printing.busy == nil { await Task.yield() }
        rig.printing.setMinWall(2, of: "tray")
        await check.value
        #expect(rig.printing.outcome(of: "tray") == nil && rig.printing.busy == nil)
        await rig.builder.stop()
    }

    @Test func theInspectorHasASectionForPrintingForAPartWithSteps() async throws {
        let rig = try Rig()
        let tree = FeatureTreeModel(store: rig.store, builder: rig.builder)
        func inspector(_ printing: PrintModel?) throws -> Int {
            let view = InspectorView(
                model: InspectorModel(store: rig.store), component: "tray", level: .engineer, highlight: nil, features: tree, printing: printing)
            return try hostedSnapshot(view.background(.white), size: CGSize(width: 340, height: 2200), name: "inspector-print").darkPixels
        }
        let without = try inspector(nil)
        let before = try inspector(rig.printing)
        #expect(before > without + 3000, "the section adds its controls: \(without) -> \(before) dark pixels")
        await rig.printing.run("tray")
        let after = try inspector(rig.printing)
        #expect(after > before + 2000, "and its lines after the check: \(before) -> \(after)")
        let panel = PrintView(model: rig.printing, part: "tray").padding(12).background(.white)
        let alone = try hostedSnapshot(panel, size: CGSize(width: 340, height: 300), name: "print-panel")
        #expect(alone.darkPixels > 3000, "\(alone.darkPixels)")
        await rig.builder.stop()
    }
}

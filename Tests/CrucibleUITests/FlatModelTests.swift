import CoreGraphics
import CrucibleCore
import CrucibleFlow
import Foundation
import PDFKit
import Testing

@testable import CrucibleCAD
@testable import CrucibleUI

private let engineIsThere = CADEngine.isAvailable()

/// A plate 80 × 50 × 2 mm with a wall bent up from its 80 mm edge at y = 0, bend radius 3 mm: the steps of a sheet part.
private func sheetSteps(wall: CADValue = 30) -> [CADFeature] {
    [
        .box("plate", size: [80, 50, 2]),
        .flange("wall", base: "plate", from: [0, 0, 0], to: [80, 0, 0], toward: "top", height: wall, radius: 3),
    ]
}

/// What the bend takes in the flat sheet and the wall beyond it: the strip the flange adds to the blank.
private func strip(k: Double = 0.44, wall: Double = 30) -> Double { Double.pi / 2 * (3 + k * 2) + wall }

/// Which parts can be laid flat, the k each keeps and what the window calls the files; none of it needs the engine.
@MainActor @Suite struct FlatChoiceTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let model: FlatModel

    init() throws {
        model = FlatModel(store: store, builder: nil)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
    }

    private func add(_ id: ComponentID, _ features: [CADFeature], result: String? = nil) throws {
        let recipe = CADPartRecipe(features: features, result: result)
        try store.apply(CADPart.new(id, name: "Деталь \(id.raw)", parent: "tunnel", parameters: [], recipe: recipe), origin: .cli)
    }

    @Test func aPartIsSheetMetalWhenItsResultIsAFlange() throws {
        let hole = CADFeature.hole("bore", base: "wall", at: [10, 0, 10], axis: "y", radius: 2, distance: 5)
        try add("bracket", sheetSteps())
        try add("block", [.box("body", size: [40, 20, 10])])
        try add("drilled", sheetSteps() + [hole])
        try add("named", sheetSteps() + [hole], result: "wall")
        #expect(model.isSheetMetal("bracket") && model.isSheetMetal("named"), "the last step, or the step the result names, is a flange")
        #expect(!model.isSheetMetal("block") && !model.isSheetMetal("drilled"), "a box, or a hole after the flange")
        #expect(!model.isSheetMetal("tunnel") && !model.isSheetMetal("ghost"), "not a CAD part, and no part")
    }

    @Test func aPartStartsWithTheMiddleKAndEachPartKeepsItsOwn() {
        #expect(model.k(of: "a") == 0.44 && model.k(of: "a") == CADFlatPattern.defaultK)
        model.setK(0.5, of: "a")
        #expect(model.k(of: "a") == 0.5 && model.k(of: "b") == 0.44)
    }

    @Test func withoutTheEngineNothingCanBeLaidFlatAndNothingHappens() async throws {
        try add("bracket", sheetSteps())
        #expect(!model.canRun)
        await model.run("bracket")
        #expect(model.outcome(of: "bracket") == nil && model.busy == nil)
    }

    @Test func aPartIsSavedUnderItsOwnNameAndTheWordForALayout() throws {
        try add("bracket", sheetSteps())
        #expect(model.fileName(of: "bracket", as: .dxf) == "Деталь bracket, развёртка.dxf")
        #expect(model.fileName(of: "ghost", as: .pdf) == "Заготовка, развёртка.pdf")
    }

    @Test func theSummaryNamesTheBlankTheSheetTheBendsAndHolesAndTheScale() {
        let pattern = CADFlatPattern(
            outline: [[0, 0], [80, 0], [80, 86.0947], [0, 86.0947], [0, 0]], holes: [.circle(centre: [10, 10], radius: 2)],
            bends: [CADFlatPattern.Bend(from: [0, 56], to: [80, 56], angle: 90, radius: 3, raised: true)], thickness: 2, k: 0.44)
        #expect(FlatModel.summary(of: pattern, scale: "1:1") == "Заготовка 80 × 86.09 мм из листа 2 мм, k = 0.44. Изгибов: 1, отверстий: 1. Масштаб 1:1")
    }
}

/// The bracket in a wind tunnel, and the model that lays it flat.
@MainActor private struct Rig {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let flat: FlatModel

    init(steps: [CADFeature] = sheetSteps()) throws {
        flat = FlatModel(store: store, builder: builder)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        try store.apply(
            CADPart.new(
                "bracket", name: "Кронштейн", parent: "tunnel", parameters: [], recipe: CADPartRecipe(features: steps),
                values: ["z": .number(0.5)]),
            origin: .cli)
    }

    func laid() -> (CADFlatPattern, CADSheet)? {
        guard case .laid(let pattern, let sheet)? = flat.outcome(of: "bracket") else { return nil }
        return (pattern, sheet)
    }
}

/// A part laid flat from the window; FreeCAD lays it out, so the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct FlatModelTests {
    @Test func aPartIsLaidFlatAsItStandsWithAPictureOfTheSheetAndTheModelIsNotChanged() async throws {
        let rig = try Rig()
        let before = rig.store.graph
        await rig.flat.run("bracket")
        let (pattern, sheet) = try #require(rig.laid(), "\(String(describing: rig.flat.outcome(of: "bracket")))")
        #expect(abs(pattern.size.x - 80) < 1e-6 && abs(pattern.size.y - (50 + strip())) < 1e-6, "\(pattern.size)")
        #expect(pattern.bends.count == 1 && pattern.holes.isEmpty && pattern.k == 0.44)
        #expect(sheet.scale.label == "1:1")
        #expect(sheet.items.contains { if case .text("Кронштейн, flat pattern", _, _, _) = $0 { true } else { false } }, "the title block")
        let picture = try #require(rig.flat.picture(of: "bracket"))
        #expect(picture.width == DrawingModel.pictureWidth && picture.height == 990, "\(picture.width) x \(picture.height)")
        #expect(rig.flat.busy == nil && rig.store.graph == before)
        await rig.builder.stop()
    }

    @Test func anotherKForgetsTheLayoutAndMovesTheBlankAndTheSameKChangesNothing() async throws {
        let rig = try Rig()
        await rig.flat.run("bracket")
        rig.flat.setK(0.44, of: "bracket")
        #expect(rig.laid() != nil, "the same k is the same question")
        rig.flat.setK(0.5, of: "bracket")
        #expect(rig.flat.outcome(of: "bracket") == nil && rig.flat.picture(of: "bracket") == nil)
        await rig.flat.run("bracket")
        let (pattern, _) = try #require(rig.laid())
        #expect(pattern.k == 0.5 && abs(pattern.size.y - (50 + strip(k: 0.5))) < 1e-6, "\(pattern.k) \(pattern.size)")
        await rig.builder.stop()
    }

    @Test func aLayoutGoesWhenThePartIsEditedOrRenamedAndStaysWhenItIsOnlyMoved() async throws {
        let rig = try Rig()
        await rig.flat.run("bracket")
        try rig.store.apply(.set("bracket", "z", .number(1.5)), origin: .user)
        #expect(rig.laid() != nil, "the same solid in another place is the same layout")
        try rig.store.apply(.rename("bracket", "Уголок"), origin: .user)
        #expect(rig.flat.outcome(of: "bracket") == nil, "the title block would carry the old name")
        await rig.flat.run("bracket")
        #expect(rig.laid() != nil)
        let taller = try CADPart.text(of: CADPartRecipe(features: sheetSteps(wall: 40)))
        try rig.store.apply(.set("bracket", "recipe", .text(taller)), origin: .user)
        #expect(rig.flat.outcome(of: "bracket") == nil && rig.flat.picture(of: "bracket") == nil, "a layout of the old solid is not shown")
        await rig.flat.run("bracket")
        let (pattern, _) = try #require(rig.laid())
        #expect(abs(pattern.size.y - (50 + strip(wall: 40))) < 1e-6, "\(pattern.size)")
        await rig.builder.stop()
    }

    @Test func aKChangedWhileTheEngineWorksIsNotGivenTheLayoutOfTheOldOne() async throws {
        let rig = try Rig()
        let layout = Task { await rig.flat.run("bracket") }
        while rig.flat.busy == nil { await Task.yield() }
        rig.flat.setK(0.5, of: "bracket")
        await layout.value
        #expect(rig.flat.outcome(of: "bracket") == nil && rig.flat.busy == nil)
        await rig.builder.stop()
    }

    @Test func aKOutsideZeroAndOneIsRefusedInTheWordsOfTheWindow() async throws {
        let rig = try Rig()
        for k in [1.5, -0.1] {
            rig.flat.setK(k, of: "bracket")
            await rig.flat.run("bracket")
            #expect(rig.flat.outcome(of: "bracket") == .refused("Коэффициент k — число от 0 до 1"), "\(k)")
            #expect(rig.flat.picture(of: "bracket") == nil)
        }
        rig.flat.setK(.nan, of: "bracket")
        rig.flat.setK(.infinity, of: "bracket")
        #expect(rig.flat.k(of: "bracket") == -0.1, "what is not a number is not taken")
        rig.flat.setK(0.4, of: "bracket")
        #expect(rig.flat.outcome(of: "bracket") == nil, "a new k is a new question")
        await rig.builder.stop()
    }

    @Test func aPartThatIsNotBentFromASheetIsRefusedWithTheStepThatEndsIt() async throws {
        let rig = try Rig(steps: [.box("body", size: [40, 20, 10])])
        await rig.flat.run("bracket")
        guard case .refused(let why)? = rig.flat.outcome(of: "bracket") else {
            Issue.record("no refusal: \(String(describing: rig.flat.outcome(of: "bracket")))")
            return
        }
        #expect(why.contains("body, is a box, not a flange"), "\(why)")
        #expect(rig.flat.picture(of: "bracket") == nil)
        await rig.builder.stop()
    }

    @Test func aBlankTooBigForTheSheetIsRefusedInTheWordsOfTheWindow() async throws {
        let rig = try Rig(steps: [
            .box("plate", size: [3_000_000, 50, 2]),
            .flange("wall", base: "plate", from: [0, 0, 0], to: [3_000_000, 0, 0], toward: "top", height: 10),
        ])
        await rig.flat.run("bracket")
        guard case .refused(let why)? = rig.flat.outcome(of: "bracket") else {
            Issue.record("no refusal: \(String(describing: rig.flat.outcome(of: "bracket")))")
            return
        }
        #expect(why.contains("не умещается на листе 297 × 210 мм"), "\(why)")
        #expect(rig.flat.picture(of: "bracket") == nil)
        await rig.builder.stop()
    }

    @Test func theLayoutIsSavedInEachFormatAndWhatCannotBeWrittenIsSaid() async throws {
        let rig = try Rig()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-flat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(rig.flat.save("bracket", as: .pdf, to: folder.appendingPathComponent("early.pdf")) == "Развёртки нет: сначала «Развернуть»")
        await rig.flat.run("bracket")
        for format in CADSheet.Format.allCases {
            let file = folder.appendingPathComponent(rig.flat.fileName(of: "bracket", as: format))
            #expect(rig.flat.save("bracket", as: format, to: file) == nil, "\(format)")
            let written = try Data(contentsOf: file)
            if format == .pdf {
                // A PDF carries the moment it was made, so two of the same sheet differ in a few bytes.
                #expect(PDFDocument(data: written)?.page(at: 0)?.string?.contains("Кронштейн") == true, "the PDF is a page with the name on it")
            } else {
                #expect(try written == rig.laid()?.1.data(as: format), "\(format) is the sheet's own bytes")
            }
        }
        #expect(rig.flat.fileName(of: "bracket", as: .svg) == "Кронштейн, развёртка.svg")
        let locked = folder.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let said = rig.flat.save("bracket", as: .dxf, to: locked.appendingPathComponent("bracket.dxf"))
        #expect(said?.hasPrefix("bracket.dxf: ") == true, "\(said ?? "no message")")
        await rig.builder.stop()
    }

    @Test func theInspectorHasASectionForTheFlatPatternOnlyForAPartThatEndsInAFlange() async throws {
        let rig = try Rig()
        try rig.store.apply(
            CADPart.new(
                "block", name: "Брусок", parent: "tunnel", parameters: [], recipe: CADPartRecipe(features: [.box("body", size: [40, 20, 10])])),
            origin: .cli)
        let tree = FeatureTreeModel(store: rig.store, builder: rig.builder)
        func inspector(_ part: ComponentID, _ flat: FlatModel?) throws -> Int {
            let view = InspectorView(
                model: InspectorModel(store: rig.store), component: part, level: .engineer, highlight: nil, features: tree, flat: flat)
            return try hostedSnapshot(view.background(.white), size: CGSize(width: 340, height: 2200), name: "inspector-flat").darkPixels
        }
        let without = try inspector("bracket", nil)
        let before = try inspector("bracket", rig.flat)
        #expect(before > without + 150, "the section adds its controls: \(without) -> \(before) dark pixels")
        await rig.flat.run("bracket")
        let after = try inspector("bracket", rig.flat)
        #expect(after > before + 250, "and the picture of the sheet after it is laid out: \(before) -> \(after)")
        #expect(try inspector("block", nil) == inspector("block", rig.flat), "a block is not bent from a sheet: no section")
        let panel = FlatView(model: rig.flat, part: "bracket").padding(12).background(.white)
        let alone = try hostedSnapshot(panel, size: CGSize(width: 340, height: 420), name: "flat-panel")
        #expect(alone.darkPixels > 600, "\(alone.darkPixels)")
        await rig.builder.stop()
    }
}

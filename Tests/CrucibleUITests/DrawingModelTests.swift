import CoreGraphics
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import PDFKit
import Testing

@testable import CrucibleCAD
@testable import CrucibleUI

private let engineIsThere = CADEngine.isAvailable()

/// The sides a drawing shows and what the window calls them; none of it needs the engine.
@MainActor @Suite struct DrawingChoiceTests {
    private func model(builder: CADPartBuilder? = nil) -> DrawingModel { DrawingModel(store: ProjectStore(registry: FlowKinds.registry), builder: builder) }

    @Test func aPartStartsWithTheUsualSidesAndEachPartKeepsItsOwn() {
        let model = model()
        #expect(model.sides(of: "plate") == [.front, .top, .left, .iso])
        model.toggle(.iso, of: "plate")
        #expect(model.sides(of: "plate") == [.front, .top, .left] && model.sides(of: "other") == [.front, .top, .left, .iso])
    }

    @Test func aSideComesInTheOrderOfTheSheetAndOneSideAlwaysStays() {
        let model = model()
        model.toggle(.bottom, of: "plate")
        model.toggle(.back, of: "plate")
        #expect(model.sides(of: "plate") == [.front, .back, .top, .bottom, .left, .iso], "the order of the sides, not of the clicks")
        for side in [CADDrawing.Side.back, .top, .bottom, .left, .iso] { model.toggle(side, of: "plate") }
        #expect(model.sides(of: "plate") == [.front])
        model.toggle(.front, of: "plate")
        #expect(model.sides(of: "plate") == [.front], "the last side cannot be taken away")
    }

    @Test func aSectionStandsOnASideThatIsDrawnAndGoesWithIt() {
        let model = model()
        #expect(model.section(of: "plate") == nil)
        model.setSection(.top, of: "plate")
        model.setSectionPlace(4, of: "plate")
        #expect(model.section(of: "plate") == .init(side: .top, at: 4) && model.sides(of: "plate") == [.front, .top, .left, .iso])
        // Another side that is not drawn yet is drawn; the place was along another axis and goes.
        model.setSection(.back, of: "plate")
        #expect(model.section(of: "plate") == .init(side: .back, at: nil) && model.sides(of: "plate") == [.front, .back, .top, .left, .iso])
        // The same side again keeps the place.
        model.setSectionPlace(7, of: "plate")
        model.setSection(.back, of: "plate")
        #expect(model.section(of: "plate")?.at == 7)
        // Taking the side away takes the section with it; the isometric view cannot be cut; each part has its own.
        model.setSection(.iso, of: "plate")
        #expect(model.section(of: "plate")?.side == .back, "an isometric view looks along no axis")
        model.setSection(.left, of: "other")
        model.toggle(.back, of: "plate")
        #expect(model.section(of: "plate") == nil && model.section(of: "other")?.side == .left)
        model.setSection(.front, of: "other")
        model.setSection(nil, of: "other")
        #expect(model.section(of: "other") == nil)
        model.setSectionPlace(3, of: "other")
        #expect(model.section(of: "other") == nil, "a place without a section is nothing")
    }

    @Test func anAssemblyIsPulledApartAlongAnAxisInItsIsometricViewAndOnlyAnAssemblyIs() throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        try store.apply(.add(Component(id: "unit", kind: "group", name: "Узел", parent: "tunnel")), origin: .cli)
        try store.apply(try CADPart.new("plate", name: "Пластина", parent: "unit", parameters: [], recipe: CADPartRecipe(features: [.box("body", size: [10, 10, 10])])), origin: .cli)
        let model = DrawingModel(store: store, builder: nil)
        #expect(model.explosion(of: "unit") == nil)
        model.toggle(.iso, of: "unit")
        model.setExplosion(.z, of: "unit")
        #expect(model.explosion(of: "unit") == Explosion(group: "unit", axis: .z, factor: 1), "pulled apart, a factor of 1 until it is told")
        #expect(model.sides(of: "unit").contains(.iso), "the isometric view, which is what is pulled apart, is drawn")
        model.setExplosionFactor(2.5, of: "unit")
        model.setExplosion(.x, of: "unit")
        #expect(model.explosion(of: "unit") == Explosion(group: "unit", axis: .x, factor: 2.5), "another axis keeps how far")
        model.setExplosionFactor(0, of: "unit")
        model.setExplosionFactor(.nan, of: "unit")
        #expect(model.explosion(of: "unit")?.factor == 2.5, "how far is a number above 0")
        model.toggle(.iso, of: "unit")
        #expect(model.explosion(of: "unit") == nil, "with no isometric view there is nothing to pull apart")
        model.setExplosion(.y, of: "unit")
        model.setExplosion(nil, of: "unit")
        #expect(model.explosion(of: "unit") == nil)
        model.setExplosion(.y, of: "plate")
        model.setExplosionFactor(3, of: "plate")
        #expect(model.explosion(of: "plate") == nil, "a part is not pulled apart")
    }

    @Test func aGroupThatHoldsCADPartsIsDrawnAsAnAssemblyAndNothingElseIs() throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        try store.apply(.add(Component(id: "empty", kind: "group", name: "Пусто", parent: "tunnel")), origin: .cli)
        try store.apply(.add(Component(id: "unit", kind: "group", name: "Узел", parent: "tunnel")), origin: .cli)
        try store.apply(try CADPart.new("plate", name: "Пластина", parent: "unit", parameters: [], recipe: CADPartRecipe(features: [.box("body", size: [10, 10, 10])])), origin: .cli)
        let model = DrawingModel(store: store, builder: nil)
        #expect(model.isAssembly("unit"))
        #expect(!model.isAssembly("plate") && !model.isAssembly("empty") && !model.isAssembly("tunnel") && !model.isAssembly("ghost"))
    }

    @Test func aGroupThatHoldsNoPartsIsRefusedInTheWordsOfTheWindow() async throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        try store.apply(.add(Component(id: "empty", kind: "group", name: "Пусто", parent: "tunnel")), origin: .cli)
        let model = DrawingModel(store: store, builder: CADPartBuilder())
        await model.run("empty")
        #expect(model.outcome(of: "empty") == .refused("В группе «empty» нет CAD-деталей"), "\(String(describing: model.outcome(of: "empty")))")
    }

    @Test func everySideHasItsOwnTitleInTheWindow() {
        let titles = CADDrawing.Side.allCases.map(DrawingModel.title(of:))
        #expect(Set(titles).count == CADDrawing.Side.allCases.count)
        #expect(titles.allSatisfy { title in !CADDrawing.Side.allCases.map(\.rawValue).contains(title.lowercased()) }, "\(titles)")
    }

    @Test func withoutTheEngineNothingCanBeDrawnAndNothingHappens() async {
        let model = model()
        #expect(!model.canRun)
        await model.run("plate")
        #expect(model.outcome(of: "plate") == nil && model.busy == nil)
    }

    @Test func aPartIsSavedUnderItsOwnNameWithTheEndingOfTheFormat() throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        let model = DrawingModel(store: store, builder: nil)
        #expect(model.fileName(of: "tunnel", as: .dxf) == "Труба.dxf")
        #expect(model.fileName(of: "ghost", as: .pdf) == "Чертёж.pdf")
    }
}

/// A plate 80 x 40 x 5 mm with a 6.6 mm hole, in a wind tunnel, and the model that draws it.
@MainActor private struct Rig {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let drawing: DrawingModel

    init(size: [CADValue] = [80, 40, 5]) throws {
        drawing = DrawingModel(store: store, builder: builder)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        let recipe = CADPartRecipe(features: [
            .box("body", size: size), .cylinder("bore", radius: 3.3, height: 5, at: [40, 20, 0]), .cut("plate", base: "body", tool: "bore"),
        ])
        try store.apply(
            CADPart.new("plate", name: "Пластина", parent: "tunnel", parameters: [], recipe: recipe, values: ["z": .number(0.5)]), origin: .cli)
    }

    func drawnSheet() -> CADSheet? {
        guard case .drawn(let sheet)? = drawing.outcome(of: "plate") else { return nil }
        return sheet
    }
}

/// A block 40 x 20 x 10 mm and a pin 6 mm across in a group, in a wind tunnel, and the model that draws the group.
@MainActor private struct AssemblyRig {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let drawing: DrawingModel

    init() throws {
        drawing = DrawingModel(store: store, builder: builder)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        try store.apply(.add(Component(id: "unit", kind: "group", name: "Узел", parent: "tunnel")), origin: .cli)
        let block = CADPartRecipe(features: [
            .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
        ])
        try store.apply(try CADPart.new("block", name: "Блок", parent: "unit", parameters: [], recipe: block), origin: .cli)
        let pin = CADPartRecipe(features: [.cylinder("pin", radius: 3, height: 30)])
        try store.apply(try CADPart.new("pin", name: "Штифт", parent: "unit", parameters: [], recipe: pin, values: ["x": .number(0.02), "y": .number(0.01)]), origin: .cli)
    }

    func drawnSheet() -> CADSheet? {
        guard case .drawn(let sheet)? = drawing.outcome(of: "unit") else { return nil }
        return sheet
    }
}

/// A part drawn from the window; FreeCAD projects it, so the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct DrawingModelTests {
    @Test func aPartIsDrawnAsItStandsWithAPictureOfTheSheetAndTheModelIsNotChanged() async throws {
        let rig = try Rig()
        let before = rig.store.graph
        await rig.drawing.run("plate")
        let sheet = try #require(rig.drawnSheet(), "\(String(describing: rig.drawing.outcome(of: "plate")))")
        #expect(sheet.scale.label == "1:1" && sheet.dimensions == ["80", "5", "40", "Ø6.6"], "\(sheet.scale.label) \(sheet.dimensions)")
        #expect(sheet.placements.map(\.side) == [.front, .top, .left, .iso])
        #expect(sheet.items.contains { if case .text("Пластина", _, _, _) = $0 { true } else { false } }, "the part's name is the title")
        let picture = try #require(rig.drawing.picture(of: "plate"))
        #expect(picture.width == DrawingModel.pictureWidth && picture.height == 990, "\(picture.width) x \(picture.height)")
        #expect(rig.drawing.busy == nil && rig.store.graph == before)
        await rig.builder.stop()
    }

    @Test func choosingOtherSidesForgetsTheDrawingOfTheOldOnes() async throws {
        let rig = try Rig()
        await rig.drawing.run("plate")
        #expect(rig.drawnSheet() != nil && rig.drawing.picture(of: "plate") != nil)
        rig.drawing.toggle(.iso, of: "plate")
        #expect(rig.drawing.outcome(of: "plate") == nil && rig.drawing.picture(of: "plate") == nil)
        await rig.drawing.run("plate")
        #expect(rig.drawnSheet()?.placements.map(\.side) == [.front, .top, .left])
        await rig.builder.stop()
    }

    @Test func aSectionIsDrawnFromTheWindowAndChoosingItForgetsTheDrawingBefore() async throws {
        let rig = try Rig()
        await rig.drawing.run("plate")
        #expect(rig.drawnSheet() != nil)
        rig.drawing.setSection(.front, of: "plate")
        #expect(rig.drawing.outcome(of: "plate") == nil, "the drawing was of another question")
        await rig.drawing.run("plate")
        let sheet = try #require(rig.drawnSheet(), "\(String(describing: rig.drawing.outcome(of: "plate")))")
        #expect(sheet.items.contains { if case .polyline(_, .hatch) = $0 { true } else { false } }, "the cut face is hatched")
        #expect(sheet.items.contains { if case .text("A–A", _, _, _) = $0 { true } else { false } })
        // A place the plane does not reach is refused in the words of the engine, and the window shows them.
        rig.drawing.setSectionPlace(90, of: "plate")
        await rig.drawing.run("plate")
        guard case .refused(let why)? = rig.drawing.outcome(of: "plate") else {
            Issue.record("no refusal: \(String(describing: rig.drawing.outcome(of: "plate")))")
            return
        }
        #expect(why.contains("misses the part"), "\(why)")
        await rig.builder.stop()
    }

    @Test func aDrawingGoesWhenThePartIsEditedOrRenamedAndStaysWhenItIsOnlyMoved() async throws {
        let rig = try Rig()
        await rig.drawing.run("plate")
        try rig.store.apply(.set("plate", "z", .number(1.5)), origin: .user)
        #expect(rig.drawnSheet() != nil, "the same solid in another place is the same drawing")
        try rig.store.apply(.rename("plate", "Накладка"), origin: .user)
        #expect(rig.drawing.outcome(of: "plate") == nil, "the title block would carry the old name")
        await rig.drawing.run("plate")
        #expect(rig.drawnSheet() != nil)
        let thicker = try CADPart.text(of: CADPartRecipe(features: [.box("body", size: [80, 40, 10])]))
        try rig.store.apply(.set("plate", "recipe", .text(thicker)), origin: .user)
        #expect(rig.drawing.outcome(of: "plate") == nil && rig.drawing.picture(of: "plate") == nil, "a drawing of the old solid is not shown")
        await rig.builder.stop()
    }

    @Test func aChoiceChangedWhileTheEngineWorksIsNotGivenTheDrawingOfTheOldOne() async throws {
        let rig = try Rig()
        let drawing = Task { await rig.drawing.run("plate") }
        while rig.drawing.busy == nil { await Task.yield() }
        rig.drawing.toggle(.iso, of: "plate")
        await drawing.value
        #expect(rig.drawing.outcome(of: "plate") == nil && rig.drawing.busy == nil)
        await rig.builder.stop()
    }

    @Test func anExplosionChosenWhileTheEngineWorksIsNotGivenTheDrawingOfTheOldChoice() async throws {
        let rig = try AssemblyRig()
        let drawing = Task { await rig.drawing.run("unit") }
        while rig.drawing.busy == nil { await Task.yield() }
        rig.drawing.setExplosion(.z, of: "unit")
        await drawing.value
        #expect(rig.drawing.outcome(of: "unit") == nil && rig.drawing.busy == nil, "the drawing was of the assembly as it stands")
        await rig.builder.stop()
    }

    @Test func aPartTooBigForTheSheetIsRefusedInTheWordsOfTheWindow() async throws {
        let rig = try Rig(size: [300_000, 40, 5])
        await rig.drawing.run("plate")
        guard case .refused(let why)? = rig.drawing.outcome(of: "plate") else {
            Issue.record("no refusal: \(String(describing: rig.drawing.outcome(of: "plate")))")
            return
        }
        #expect(why.contains("не умещаются на листе 297 × 210 мм"), "\(why)")
        #expect(rig.drawing.picture(of: "plate") == nil)
        await rig.builder.stop()
    }

    @Test func theDrawingIsSavedInEachFormatAndWhatCannotBeWrittenIsSaid() async throws {
        let rig = try Rig()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-sheet-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(rig.drawing.save("plate", as: .pdf, to: folder.appendingPathComponent("early.pdf")) == "Чертежа нет: сначала «Начертить»")
        await rig.drawing.run("plate")
        for format in CADSheet.Format.allCases {
            let file = folder.appendingPathComponent(rig.drawing.fileName(of: "plate", as: format))
            #expect(rig.drawing.save("plate", as: format, to: file) == nil, "\(format)")
            let written = try Data(contentsOf: file)
            if format == .pdf {
                // A PDF carries the moment it was made, so two of the same sheet differ in a few bytes.
                #expect(PDFDocument(data: written)?.page(at: 0)?.string?.contains("Пластина") == true, "the PDF is a page with the name on it")
            } else {
                #expect(try written == rig.drawnSheet()?.data(as: format), "\(format) is the sheet's own bytes")
            }
        }
        #expect(rig.drawing.fileName(of: "plate", as: .svg) == "Пластина.svg")
        let locked = folder.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let said = rig.drawing.save("plate", as: .dxf, to: locked.appendingPathComponent("plate.dxf"))
        #expect(said?.hasPrefix("plate.dxf: ") == true, "\(said ?? "no message")")
        await rig.builder.stop()
    }

    @Test func anAssemblyIsDrawnFromTheWindowWithItsPartsListed() async throws {
        let rig = try AssemblyRig()
        let before = rig.store.graph
        await rig.drawing.run("unit")
        let sheet = try #require(rig.drawnSheet(), "\(String(describing: rig.drawing.outcome(of: "unit")))")
        #expect(sheet.placements.map(\.side) == [.front, .top, .left, .iso])
        let words = sheet.items.compactMap { item -> String? in if case .text(let text, _, _, _) = item { text } else { nil } }
        #expect(["Узел", "Qty", "Блок", "Штифт"].allSatisfy(words.contains), "the title and the list of parts: \(words)")
        #expect(rig.drawing.picture(of: "unit") != nil && rig.store.graph == before, "the picture, and the model is not changed")
        await rig.builder.stop()
    }

    @Test func anAssemblyIsDrawnPulledApartFromTheWindowAndChoosingItForgetsTheDrawingBefore() async throws {
        func centreLines(_ sheet: CADSheet) -> Int {
            sheet.items.filter { if case .polyline(_, .centre) = $0 { true } else { false } }.count
        }
        let rig = try AssemblyRig()
        await rig.drawing.run("unit")
        let plain = centreLines(try #require(rig.drawnSheet()))
        rig.drawing.setExplosion(.z, of: "unit")
        #expect(rig.drawing.outcome(of: "unit") == nil, "the drawing of the old choice no longer stands")
        await rig.drawing.run("unit")
        // The pin stands at the middle of the assembly, 30 mm high; the block does not, and goes along z with a trail.
        #expect(centreLines(try #require(rig.drawnSheet())) == plain + 1, "a trail for the block")
        rig.drawing.setExplosion(nil, of: "unit")
        await rig.drawing.run("unit")
        #expect(centreLines(try #require(rig.drawnSheet())) == plain, "put back, drawn as it stands")
        await rig.builder.stop()
    }

    @Test func anAssemblyDrawingGoesWhenAnythingItIsMadeOfChangesAndStaysWhenItIsOnlyMovedAsAWhole() async throws {
        let rig = try AssemblyRig()
        func drawn() async -> Bool {
            await rig.drawing.run("unit")
            return rig.drawnSheet() != nil
        }
        func edit(_ command: Command, _ what: String) async throws {
            #expect(await drawn(), "before \(what)")
            try rig.store.apply(command, origin: .user)
            #expect(rig.drawing.outcome(of: "unit") == nil && rig.drawing.picture(of: "unit") == nil, "a drawing from before \(what) is not shown")
        }
        try await edit(.set("pin", "x", .number(0.03)), "a part is moved: the parts stand elsewhere")
        try await edit(.rename("pin", "Палец"), "a part is renamed: its name is in the list")
        try await edit(.rename("unit", "Агрегат"), "the group is renamed: the title block carries its name")
        try await edit(.set("block", "material", .choice("steel")), "a part is made of steel: the list names the material")
        let taller = try CADPart.text(of: CADPartRecipe(features: [.cylinder("pin", radius: 3, height: 40)]))
        try await edit(.set("pin", "recipe", .text(taller)), "a part is edited: its solid is another")
        // The group as a whole in another place keeps the parts where they stand with one another.
        #expect(await drawn())
        try rig.store.apply(.set("unit", "z", .number(0.5)), origin: .user)
        #expect(rig.drawnSheet() != nil, "the same parts in the same places with one another")
        await rig.builder.stop()
    }

    @Test func theInspectorOfAnAssemblyHasASectionForTheDrawing() async throws {
        let rig = try AssemblyRig()
        func inspector(_ drawing: DrawingModel?) throws -> Int {
            let view = InspectorView(model: InspectorModel(store: rig.store), component: "unit", level: .engineer, highlight: nil, drawing: drawing)
            return try hostedSnapshot(view.background(.white), size: CGSize(width: 340, height: 1100), name: "inspector-assembly-drawing").darkPixels
        }
        let without = try inspector(nil), with = try inspector(rig.drawing)
        #expect(with > without + 150, "the section adds its controls: \(without) -> \(with) dark pixels")
        await rig.builder.stop()
    }

    @Test func theInspectorHasASectionForTheDrawingWithItsPicture() async throws {
        let rig = try Rig()
        let tree = FeatureTreeModel(store: rig.store, builder: rig.builder)
        func inspector(_ drawing: DrawingModel?) throws -> Int {
            let view = InspectorView(
                model: InspectorModel(store: rig.store), component: "plate", level: .engineer, highlight: nil, features: tree, drawing: drawing)
            return try hostedSnapshot(view.background(.white), size: CGSize(width: 340, height: 1100), name: "inspector-drawing").darkPixels
        }
        let without = try inspector(nil)
        let before = try inspector(rig.drawing)
        #expect(before > without + 150, "the section adds its controls: \(without) -> \(before) dark pixels")
        await rig.drawing.run("plate")
        let after = try inspector(rig.drawing)
        #expect(after > before + 250, "and the picture of the sheet after it is drawn: \(before) -> \(after)")
        let panel = DrawingView(model: rig.drawing, part: "plate").padding(12).background(.white)
        let alone = try hostedSnapshot(panel, size: CGSize(width: 340, height: 420), name: "drawing-panel")
        #expect(alone.darkPixels > 600, "\(alone.darkPixels)")
        await rig.builder.stop()
    }
}

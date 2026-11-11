import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import PDFKit
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_drawing` draws what FreeCAD built on a sheet and writes it as PDF, SVG or DXF; the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADDrawingToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox
    private let folder: URL

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-drawing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    /// A block 40 x 20 x 10 mm called Block, with a 6.4 mm hole through it at (20, 10), made of `material` when it is given.
    private func buildTheBlock(id: String = "block", material: String? = nil) async {
        var block: [String: JSONValue] = [
            "id": .string(id), "name": "Block",
            "features": [
                ["kind": "box", "id": "body", "size": [40, 20, 10]],
                ["kind": "cylinder", "id": "bore", "radius": 3.2, "height": 10, "at": [20, 10, 0]],
                ["kind": "cut", "id": "block", "base": "body", "tool": "bore"],
            ],
        ]
        if let material { block["material"] = .string(material) }
        let outcome = await call("cad_build", ["parts": [.object(block)]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    private func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

    @Test func aPartIsDrawnAsPdfSvgAndDxfWithItsViewsAndSizes() async throws {
        await buildTheBlock()
        let before = store.graph
        for format in ["pdf", "svg", "dxf"] {
            let file = folder.appendingPathComponent("block.\(format)")
            let outcome = await call("cad_drawing", ["part": "block", "path": .string(file.path)])
            #expect(outcome.result["error"] == nil, "\(format): \(outcome.result)")
            #expect(outcome.result["drawn"] == .string(file.path) && outcome.result["format"] == .string(format), "\(outcome.result)")
            // 60 mm of the part across, two views side by side: 46 + 60 s <= 277 allows 2.5:1 and no larger scale of the series.
            #expect(outcome.result["scale"] == "2.5:1" && outcome.result["views"] == ["front", "top", "left", "iso"], "\(outcome.result)")
            #expect(outcome.result["dimensions"] == ["40", "10", "20", "Ø6.4"], "width, height, depth, the hole: \(outcome.result)")
            #expect(outcome.result["bytes"] == .number(Double(try Data(contentsOf: file).count)), "\(outcome.result)")
            #expect(outcome.edits.isEmpty, "the model is not touched")
        }
        #expect(PDFDocument(url: folder.appendingPathComponent("block.pdf"))?.pageCount == 1)
        #expect(try text(folder.appendingPathComponent("block.svg")).contains("<svg"))
        let dxf = try text(folder.appendingPathComponent("block.dxf"))
        #expect(dxf.contains("AC1009") && dxf.hasSuffix("0\nEOF\n"))
        #expect(store.graph == before)
        await builder.stop()
    }

    @Test func aPartMadeOfSomethingHasItsMaterialAndMassInTheTitleBlock() async throws {
        // 8000 mm³ less the bore, 7678.3 mm³, of steel at 7850 kg/m³ is 60.27 g.
        await buildTheBlock(material: "steel")
        let steel = folder.appendingPathComponent("steel.svg")
        #expect(await call("cad_drawing", ["part": "block", "path": .string(steel.path)]).result["error"] == nil)
        let written = try text(steel)
        #expect(written.contains(">Material<") && written.contains(">steel<") && written.contains(">60.3 g<"), "no material and mass in the title block")
        await buildTheBlock(id: "plain", material: "none")
        let plain = folder.appendingPathComponent("plain.svg")
        #expect(await call("cad_drawing", ["part": "plain", "path": .string(plain.path)]).result["error"] == nil)
        #expect(!(try text(plain)).contains("Material"), "a part that is made of nothing in particular weighs nothing on paper")
        await builder.stop()
    }

    @Test func aTappedHoleIsWrittenAsItsThreadAndNotAsTheDiameterOfItsDrill() async throws {
        let plate: JSONValue = [
            "id": "plate", "name": "Plate",
            "features": [
                ["kind": "box", "id": "body", "size": [40, 30, 10]],
                ["kind": "hole", "id": "tapped", "base": "body", "at": [20, 15, 10], "axis": "z", "thread": "M6", "distance": -10],
            ],
        ]
        #expect(await call("cad_build", ["parts": [plate]]).result["error"] == nil)
        let file = folder.appendingPathComponent("plate.svg")
        let outcome = await call("cad_drawing", ["part": "plate", "path": .string(file.path)])
        #expect(outcome.result["dimensions"] == ["40", "10", "30", "M6"], "width, height, depth, the thread: \(outcome.result)")
        let svg = try text(file)
        #expect(svg.contains("M6") && !svg.contains("Ø5"), "the sheet says M6")
    }

    @Test func theViewsAreChosenByName() async throws {
        await buildTheBlock()
        let file = folder.appendingPathComponent("block.svg")
        let outcome = await call("cad_drawing", ["part": "block", "path": .string(file.path), "views": ["front", "right"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["views"] == ["front", "right"], "\(outcome.result)")
        // The hole is seen as a circle from above only, so with no view from above there is no diameter.
        #expect(outcome.result["dimensions"] == ["40", "10", "20"], "\(outcome.result)")
        await builder.stop()
    }

    @Test func theTitleIsGivenOrIsTheNameOfThePart() async throws {
        await buildTheBlock()
        let named = folder.appendingPathComponent("named.svg"), given = folder.appendingPathComponent("given.svg")
        #expect(await call("cad_drawing", ["part": "block", "path": .string(named.path)]).result["error"] == nil)
        #expect(await call("cad_drawing", ["part": "block", "path": .string(given.path), "title": "Кронштейн"]).result["error"] == nil)
        #expect(try text(named).contains(">Block<"), "the name of the part stands in the title block")
        #expect(try text(given).contains(">Кронштейн<") && !text(given).contains(">Block<"))
        await builder.stop()
    }

    @Test func aSectionIsCutWhereTheCallAsksAndTheAnswerSaysWhere() async throws {
        await buildTheBlock()
        // Across y halfway through the block, which is through the axis of the hole: the plane is at y = 10.
        let halfway = folder.appendingPathComponent("halfway.svg")
        let outcome = await call("cad_drawing", ["part": "block", "path": .string(halfway.path), "views": ["front", "top"], "section": ["view": "front"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["section"] == ["view": "front", "at": 10], "\(outcome.result)")
        #expect(outcome.result["views"] == ["front", "top"] && outcome.result["dimensions"] == ["40", "10", "20", "Ø6.4"], "\(outcome.result)")
        let svg = try text(halfway)
        #expect(svg.contains(">A–A</text>") && svg.contains("stroke-width=\"0.7\""), "the section is named and its cutting line drawn")
        // From above, across z at 4 mm.
        let placed = folder.appendingPathComponent("placed.svg")
        let second = await call("cad_drawing", ["part": "block", "path": .string(placed.path), "views": ["top", "front"], "section": ["view": "top", "at": 4]])
        #expect(second.result["section"] == ["view": "top", "at": 4], "\(second.result)")
        #expect(second.edits.isEmpty, "the model is not touched")
        // Without a section the answer has none, and the sheet no name of one.
        let plain = folder.appendingPathComponent("plain.svg")
        let third = await call("cad_drawing", ["part": "block", "path": .string(plain.path)])
        let flat = try text(plain)
        #expect(third.result["section"] == nil && !flat.contains("A–A"), "\(third.result)")
        await builder.stop()
    }

    /// A steel block 40 x 20 x 10 mm with a 6.4 mm hole, and an aluminium pin 6 mm across and 30 long standing in it, as one assembly.
    private func assembleTheUnit() async {
        let block: JSONValue = [
            "id": "block", "name": "Block", "material": "steel",
            "features": [
                ["kind": "box", "id": "body", "size": [40, 20, 10]],
                ["kind": "cylinder", "id": "bore", "radius": 3.2, "height": 10, "at": [20, 10, 0]],
                ["kind": "cut", "id": "block", "base": "body", "tool": "bore"],
            ],
        ]
        let pin: JSONValue = ["id": "pin", "name": "Pin", "material": "aluminium", "features": [["kind": "cylinder", "id": "pin", "radius": 3, "height": 30]]]
        let mates: JSONValue = [
            ["kind": "concentric", "a": ["part": "block", "axis": "z"], "b": ["part": "pin", "axis": "z"]],
            ["kind": "coincident", "a": ["part": "block", "face": "bottom"], "b": ["part": "pin", "face": "bottom"], "flush": true],
        ]
        let outcome = await call("cad_assemble", ["id": "unit", "name": "Unit", "parts": [block, pin], "ground": "block", "mates": mates])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    @Test func anAssemblyIsDrawnWithItsListOfPartsAndANumberOnEachPartOfTheIsometricView() async throws {
        await assembleTheUnit()
        let before = store.graph
        let file = folder.appendingPathComponent("unit.svg")
        let outcome = await call("cad_drawing", ["part": "unit", "path": .string(file.path)])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["views"] == ["front", "top", "left", "iso"], "\(outcome.result)")
        // 7678.3 mm³ of steel at 7850 kg/m³ is 60.3 g; 848.2 mm³ of aluminium at 2700 kg/m³ is 2.29 g. The mass of one.
        #expect(outcome.result["parts"] == ["1 Block ×1 steel 60.3 g", "2 Pin ×1 aluminium 2.29 g"], "\(outcome.result)")
        #expect(outcome.result["noBalloon"] == nil && outcome.result["hint"] == nil, "both parts show in the isometric view: \(outcome.result)")
        let written = try text(file)
        #expect(written.contains(">Qty<") && written.contains(">Block<") && written.contains(">Pin<") && written.contains(">Unit<"), "the list and the title")
        // Two balloons, circles of 3.5 mm, one for each part; the title block weighs the whole.
        #expect(written.components(separatedBy: "r=\"3.5\"").count - 1 == 2, "a balloon for each of the two parts")
        #expect(written.contains(">62.6 g<"), "60.3 + 2.29 g in the title block")
        #expect(outcome.edits.isEmpty && store.graph == before, "the model is not touched")
        await builder.stop()
    }

    @Test func anAssemblyIsDrawnPulledApartWithATrailForEachPartThatMoved() async throws {
        await assembleTheUnit()
        let centre = "stroke-dasharray=\"8 1.5 1 1.5\""
        let plain = folder.appendingPathComponent("plain.svg"), apart = folder.appendingPathComponent("apart.svg")
        let first = await call("cad_drawing", ["part": "unit", "path": .string(plain.path), "views": ["front", "iso"]])
        #expect(first.result["error"] == nil && first.result["exploded"] == nil, "\(first.result)")
        let before = store.graph
        let outcome = await call("cad_drawing", ["part": "unit", "path": .string(apart.path), "views": ["front", "iso"], "exploded": ["axis": "z", "factor": 1.5]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["exploded"] == ["axis": "z", "factor": 1.5], "\(outcome.result)")
        // The box round the assembly is 30 mm high, so its middle is at 15 mm, where the pin's middle is: the pin stays, and the block, whose
        // middle is at 5 mm, goes 15 mm down along a trail drawn as a centre line.
        let added = try text(apart).components(separatedBy: centre).count - (try text(plain)).components(separatedBy: centre).count
        #expect(added == 1, "one trail, for the block: \(added)")
        #expect(outcome.result["parts"] == first.result["parts"] && outcome.edits.isEmpty && store.graph == before, "the list is the same and the model is not touched")
        await builder.stop()
    }

    @Test func aSheetIsDrawnOnTheLargerPaperAskedForAndTheAnswerNamesThePaper() async throws {
        await assembleTheUnit()
        let small = folder.appendingPathComponent("small.svg"), large = folder.appendingPathComponent("large.svg")
        let first = await call("cad_drawing", ["part": "unit", "path": .string(small.path)])
        #expect(first.result["paper"] == "A4", "A4 when nothing asks for more: \(first.result)")
        let second = await call("cad_drawing", ["part": "unit", "path": .string(large.path), "paper": "a3"])
        #expect(second.result["error"] == nil && second.result["paper"] == "A3", "\(second.result)")
        #expect(try text(small).contains("width=\"297mm\" height=\"210mm\"") && text(large).contains("width=\"420mm\" height=\"297mm\""))
        let wrong = await call("cad_drawing", ["part": "unit", "path": .string(folder.appendingPathComponent("never.svg").path), "paper": "A5"])
        #expect(wrong.result["error"]?.string?.contains("paper must be one of A4, A3, A2") == true, "\(wrong.result)")
        await builder.stop()
    }

    private struct Failure: Error {}

    @Test func aDiameterIsWrittenWithTheFitTheCallGivesIt() async throws {
        await buildTheBlock()
        let file = folder.appendingPathComponent("fit.svg")
        let outcome = await call("cad_drawing", ["part": "block", "path": .string(file.path), "fits": ["6.4": "H7"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        guard case .array(let written)? = outcome.result["dimensions"] else { throw Failure() }
        #expect(written.contains("Ø6.4 H7"), "the hole of the block, 6.4 across: \(outcome.result)")
        #expect(try text(file).contains("Ø6.4 H7"))
        let wrong = await call("cad_drawing", ["part": "block", "path": .string(folder.appendingPathComponent("never.svg").path), "fits": ["wide": "H7"]])
        #expect(wrong.result["error"]?.string?.contains("fits must name a diameter in mm") == true, "\(wrong.result)")
        let notText = await call("cad_drawing", ["part": "block", "path": .string(folder.appendingPathComponent("never.svg").path), "fits": ["6.4": 7]])
        #expect(notText.result["error"]?.string?.contains("fits.6.4 must be text") == true, "\(notText.result)")
        await builder.stop()
    }

    @Test func anExplodedViewNeedsAnAssemblyTheIsometricViewAndAnAxis() async throws {
        await assembleTheUnit()
        await buildTheBlock()
        let file = folder.appendingPathComponent("never.svg")
        let part = await call("cad_drawing", ["part": "block", "path": .string(file.path), "exploded": ["axis": "z"]])
        #expect(part.result["error"]?.string?.contains("exploded is for an assembly") == true, "\(part.result)")
        let noIso = await call("cad_drawing", ["part": "unit", "path": .string(file.path), "views": ["front"], "exploded": ["axis": "z"]])
        #expect(noIso.result["error"]?.string?.contains("put iso among the views") == true, "\(noIso.result)")
        let wrong = await call("cad_drawing", ["part": "unit", "path": .string(file.path), "exploded": ["axis": "w"]])
        #expect(wrong.result["error"]?.string?.contains("exploded.axis must be x, y or z") == true, "\(wrong.result)")
        let none = await call("cad_drawing", ["part": "unit", "path": .string(file.path), "exploded": ["axis": "z", "factor": 0]])
        #expect(none.result["error"]?.string?.contains("exploded.factor must be a number above 0") == true, "\(none.result)")
        #expect(!FileManager.default.fileExists(atPath: file.path), "nothing is written for a call that fails")
        await builder.stop()
    }

    /// A steel block 40 x 20 x 10 mm hollowed by a chamber 10 x 6 x 4 mm that no side opens, and a steel cube 4 x 4 x 2 mm lying in the chamber.
    private func assembleTheChamber() async {
        let shell: JSONValue = [
            "id": "shell", "name": "Shell", "material": "steel",
            "features": [
                ["kind": "box", "id": "body", "size": [40, 20, 10]],
                ["kind": "box", "id": "void", "size": [10, 6, 4], "at": [15, 7, 3]],
                ["kind": "cut", "id": "shell", "base": "body", "tool": "void"],
            ],
        ]
        let cube: JSONValue = [
            "id": "cube", "name": "Cube", "material": "steel", "x": "18 mm", "y": "8 mm", "z": "4 mm", "features": [["kind": "box", "id": "cube", "size": [4, 4, 2]]],
        ]
        let outcome = await call("cad_assemble", ["id": "chamber", "name": "Chamber", "parts": [shell, cube], "ground": "shell", "mates": []])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    @Test func aPartEveryViewHidesIsNamedAndASectionThroughItGivesItsBalloon() async throws {
        await assembleTheChamber()
        let plain = await call("cad_drawing", ["part": "chamber", "path": .string(folder.appendingPathComponent("chamber.svg").path)])
        #expect(plain.result["error"] == nil, "\(plain.result)")
        #expect(plain.result["noBalloon"] == ["2 Cube"], "\(plain.result)")
        #expect(plain.result["hint"]?.string?.contains("section") == true, "\(plain.result)")
        let cut = await call(
            "cad_drawing", ["part": "chamber", "path": .string(folder.appendingPathComponent("cut.svg").path), "section": ["view": "front", "at": 10]])
        #expect(cut.result["error"] == nil && cut.result["noBalloon"] == nil && cut.result["hint"] == nil, "\(cut.result)")
        await builder.stop()
    }

    @Test func aPartDrawnAloneHasNoListOfParts() async throws {
        await buildTheBlock(material: "steel")
        let outcome = await call("cad_drawing", ["part": "block", "path": .string(folder.appendingPathComponent("block.svg").path)])
        #expect(outcome.result["error"] == nil && outcome.result["parts"] == nil, "\(outcome.result)")
        await builder.stop()
    }

    @Test func whatCannotBeDrawnIsNamedAndNothingIsTouched() async throws {
        await buildTheBlock()
        try store.apply(.add(Component(id: "plain", kind: "group", name: "Plain", parent: "tunnel")), origin: .user)
        let before = store.graph
        let file = folder.appendingPathComponent("block.pdf")
        func said(_ arguments: JSONValue) async -> String? { await call("cad_drawing", arguments).result["error"]?.string }
        #expect(await said(["part": "block", "path": "block.pdf"]) == "path must be absolute, like /Users/you/Desktop/block.pdf")
        #expect(await said(["part": "block", "path": .string(folder.appendingPathComponent("block.png").path)]) == "path must end in .pdf, .svg or .dxf")
        #expect(
            await said(["part": "block", "path": .string(folder.appendingPathComponent("no/block.pdf").path)])
                == "the folder \(folder.appendingPathComponent("no").path) does not exist")
        #expect(await said(["part": "ghost", "path": .string(file.path)])?.hasPrefix("no component ghost") == true)
        #expect(await said(["part": "tunnel", "path": .string(file.path)]) == "tunnel is a wind_tunnel; a drawing is made of a CAD part or of a group of CAD parts")
        #expect(await said(["part": "plain", "path": .string(file.path)]) == "plain holds no CAD parts")
        let sides = "front, back, top, bottom, left, right, iso"
        #expect(
            await said(["part": "block", "path": .string(file.path), "views": ["front", "oblique"]])
                == "views[1]: 'oblique' is not a side; the sides are \(sides)")
        #expect(await said(["part": "block", "path": .string(file.path), "views": ["top", "top"]]) == "views[1]: top is listed twice")
        #expect(await said(["part": "block", "path": .string(file.path), "views": []]) == "views must name at least one side: \(sides)")
        #expect(await said(["part": "block", "path": .string(file.path), "views": "front"]) == "views must be a list of sides like [\"front\", \"top\"]")
        #expect(await said(["part": "block", "path": .string(file.path), "section": "front"]) == "section must be an object like {\"view\": \"front\", \"at\": 12}")
        let cuttable = "section.view must be one of front, back, top, bottom, left, right"
        #expect(await said(["part": "block", "path": .string(file.path), "section": ["view": "iso"]]) == cuttable)
        #expect(await said(["part": "block", "path": .string(file.path), "section": ["at": 5]]) == cuttable)
        #expect(
            await said(["part": "block", "path": .string(file.path), "section": ["view": "front", "at": "five"]])
                == "section.at must be a number: the place of the plane in mm along the axis the view looks along")
        #expect(await said(["part": "block", "path": .string(file.path), "views": ["top"], "section": ["view": "front"]])?.contains("not among the views") == true)
        #expect(await said(["part": "block", "path": .string(file.path), "section": ["view": "front", "at": 25]])?.contains("misses the part") == true)
        #expect(!FileManager.default.fileExists(atPath: file.path), "nothing was written")

        try Data("old".utf8).write(to: file)
        #expect(await said(["part": "block", "path": .string(file.path)]) == "\(file.path) exists; give overwrite: true to replace it")
        #expect(try Data(contentsOf: file) == Data("old".utf8), "the file is as it was")
        let replaced = await call("cad_drawing", ["part": "block", "path": .string(file.path), "overwrite": true])
        #expect(replaced.result["error"] == nil, "\(replaced.result)")
        #expect(PDFDocument(url: file)?.pageCount == 1, "the drawing took its place")
        #expect(store.graph == before)
        await builder.stop()
    }

    @Test func aFolderThatCannotBeWrittenIsSaidSo() async throws {
        await buildTheBlock()
        let locked = folder.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let file = locked.appendingPathComponent("block.dxf")
        let said = await call("cad_drawing", ["part": "block", "path": .string(file.path)]).result["error"]?.string
        #expect(said?.hasPrefix("\(file.path) could not be written: ") == true, "\(said ?? "no error")")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await builder.stop()
    }

    @Test func aPartTooBigForTheSheetIsSaidSo() async throws {
        let long: JSONValue = ["id": "beam", "features": [["kind": "box", "id": "beam", "size": [300_000, 10, 10]]]]
        let built = await call("cad_build", ["parts": [long]])
        #expect(built.result["error"] == nil, "\(built.result)")
        let file = folder.appendingPathComponent("beam.pdf")
        let outcome = await call("cad_drawing", ["part": "beam", "path": .string(file.path)])
        #expect(outcome.result["error"]?.string == "the views of this part do not fit a sheet of 297 × 210 mm, even at 1:1000", "\(outcome.result)")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await builder.stop()
    }
}

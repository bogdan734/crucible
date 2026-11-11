import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import PDFKit
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_flat` lays a sheet-metal part flat with FreeCAD, answers with the blank's numbers and, when asked, writes the sheet as
/// PDF, SVG or DXF; the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADFlatToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox
    private let folder: URL

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-flat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    /// A plate 80 × 50 × 2 mm called Bracket with a wall of 30 mm bent up from its 80 mm edge at y = 0, bend radius 3 mm.
    private func buildTheBracket() async {
        let bracket: JSONValue = [
            "id": "bracket", "name": "Bracket",
            "features": [
                ["kind": "box", "id": "plate", "size": [80, 50, 2]],
                ["kind": "flange", "id": "wall", "base": "plate", "from": [0, 0, 0], "to": [80, 0, 0], "toward": "top", "height": 30, "radius": 3],
            ],
        ]
        let outcome = await call("cad_build", ["parts": [bracket]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    /// What the bend takes in the flat sheet, and the wall beyond it: the strip the flange adds to the blank.
    private func strip(k: Double = 0.44) -> Double { Double.pi / 2 * (3 + k * 2) + 30 }

    private func numbers(_ value: JSONValue?) -> [Double] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap(\.number)
    }

    private func text(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }

    @Test func aSheetPartIsLaidFlatAndTheAnswerHasTheNumbersOfTheBlank() async throws {
        await buildTheBracket()
        let before = store.graph
        let outcome = await call("cad_flat", ["part": "bracket"])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let size = numbers(outcome.result["size"])
        #expect(size.count == 2 && abs(size[0] - 80) < 1e-6 && abs(size[1] - (50 + strip())) < 1e-6, "\(outcome.result)")
        #expect(outcome.result["thickness"]?.number == 2 && outcome.result["k"]?.number == 0.44 && outcome.result["holes"]?.number == 0)
        guard case .array(let bends)? = outcome.result["bends"], let bend = bends.first, bends.count == 1 else {
            Issue.record("one bend expected: \(outcome.result)")
            return
        }
        #expect(bend["direction"] == "up" && bend["angle"]?.number == 90 && bend["radius"]?.number == 3, "\(bend)")
        #expect(abs((bend["length"]?.number ?? 0) - 80) < 1e-6, "\(bend)")
        #expect(outcome.result["drawn"] == nil, "no path, no file")
        #expect(outcome.edits.isEmpty && store.graph == before, "the model is not touched")
        await builder.stop()
    }

    @Test func kMovesTheBlankAndComesBackInTheAnswer() async throws {
        await buildTheBracket()
        let outcome = await call("cad_flat", ["part": "bracket", "k": 0.5])
        let size = numbers(outcome.result["size"])
        #expect(outcome.result["k"]?.number == 0.5 && size.count == 2 && abs(size[1] - (50 + strip(k: 0.5))) < 1e-6, "\(outcome.result)")
        await builder.stop()
    }

    @Test func theBlankIsWrittenAsPdfSvgAndDxfWhenAPathIsGiven() async throws {
        await buildTheBracket()
        for format in ["pdf", "svg", "dxf"] {
            let file = folder.appendingPathComponent("bracket.\(format)")
            let outcome = await call("cad_flat", ["part": "bracket", "path": .string(file.path)])
            #expect(outcome.result["error"] == nil, "\(format): \(outcome.result)")
            #expect(outcome.result["drawn"] == .string(file.path) && outcome.result["format"] == .string(format), "\(outcome.result)")
            // 80 mm across and 86.09 up fit the room of 239 × 144 mm at 1:1 and at no larger scale of the series.
            #expect(outcome.result["scale"] == "1:1", "\(outcome.result)")
            #expect(outcome.result["dimensions"] == ["80", .string(CADSheet.written(50 + strip()))], "\(outcome.result)")
            #expect(outcome.result["bytes"] == .number(Double(try Data(contentsOf: file).count)), "\(outcome.result)")
            #expect(outcome.edits.isEmpty, "the model is not touched")
        }
        #expect(PDFDocument(url: folder.appendingPathComponent("bracket.pdf"))?.pageCount == 1)
        #expect(try text(folder.appendingPathComponent("bracket.svg")).contains("stroke-dasharray"), "the bend line is dashed")
        let dxf = try text(folder.appendingPathComponent("bracket.dxf"))
        #expect(dxf.contains("AC1009") && dxf.contains("BEND") && dxf.hasSuffix("0\nEOF\n"))
        await builder.stop()
    }

    @Test func theTitleIsGivenOrIsTheNameOfThePartAndFlatPattern() async throws {
        await buildTheBracket()
        let named = folder.appendingPathComponent("named.svg"), given = folder.appendingPathComponent("given.svg")
        #expect(await call("cad_flat", ["part": "bracket", "path": .string(named.path)]).result["error"] == nil)
        #expect(await call("cad_flat", ["part": "bracket", "path": .string(given.path), "title": "Кронштейн"]).result["error"] == nil)
        #expect(try text(named).contains(">Bracket, flat pattern<"))
        #expect(try text(given).contains(">Кронштейн<") && !text(given).contains(">Bracket, flat pattern<"))
        await builder.stop()
    }

    @Test func whatCannotBeLaidFlatIsNamedAndNothingIsTouched() async throws {
        await buildTheBracket()
        let before = store.graph
        let file = folder.appendingPathComponent("bracket.dxf")
        func said(_ arguments: JSONValue) async -> String? { await call("cad_flat", arguments).result["error"]?.string }
        #expect(await said(["part": "bracket", "path": "bracket.dxf"]) == "path must be absolute, like /Users/you/Desktop/bracket.dxf")
        #expect(await said(["part": "bracket", "path": .string(folder.appendingPathComponent("bracket.png").path)]) == "path must end in .pdf, .svg or .dxf")
        #expect(
            await said(["part": "bracket", "path": .string(folder.appendingPathComponent("no/bracket.dxf").path)])
                == "the folder \(folder.appendingPathComponent("no").path) does not exist")
        #expect(await said(["part": "ghost"])?.hasPrefix("no component ghost") == true)
        #expect(await said(["part": "tunnel"]) == "tunnel is a wind_tunnel; a flat pattern is made of a CAD part")
        #expect(await said(["part": "bracket", "k": "high"]) == "k must be a number from 0 to 1")
        #expect(await said(["part": "bracket", "k": 1.5])?.contains("k must be between 0 and 1, not 1.5") == true)
        #expect(!FileManager.default.fileExists(atPath: file.path), "nothing was written")

        try Data("old".utf8).write(to: file)
        #expect(await said(["part": "bracket", "path": .string(file.path)]) == "\(file.path) exists; give overwrite: true to replace it")
        #expect(try Data(contentsOf: file) == Data("old".utf8), "the file is as it was")
        let replaced = await call("cad_flat", ["part": "bracket", "path": .string(file.path), "overwrite": true])
        #expect(replaced.result["error"] == nil, "\(replaced.result)")
        #expect(try text(file).contains("BEND"), "the sheet took its place")
        #expect(store.graph == before)
        await builder.stop()
    }

    @Test func aPartThatIsNotBentFromASheetIsSaidSoWithTheStepThatEndsIt() async throws {
        let block: JSONValue = ["id": "block", "features": [["kind": "box", "id": "body", "size": [40, 20, 10]]]]
        #expect(await call("cad_build", ["parts": [block]]).result["error"] == nil)
        let said = await call("cad_flat", ["part": "block"]).result["error"]?.string
        #expect(said?.contains("body, is a box, not a flange") == true, "\(said ?? "no error")")
        await builder.stop()
    }

    @Test func aBlankTooBigForTheSheetIsSaidSoAndNoFileIsWritten() async throws {
        let long: JSONValue = [
            "id": "strip", "features": [
                ["kind": "box", "id": "plate", "size": [3_000_000, 50, 2]],
                ["kind": "flange", "id": "wall", "base": "plate", "from": [0, 0, 0], "to": [3_000_000, 0, 0], "toward": "top", "height": 10],
            ],
        ]
        #expect(await call("cad_build", ["parts": [long]]).result["error"] == nil)
        let file = folder.appendingPathComponent("strip.pdf")
        let outcome = await call("cad_flat", ["part": "strip", "path": .string(file.path)])
        #expect(outcome.result["error"]?.string == "the flat pattern of this part does not fit a sheet of 297 × 210 mm, even at 1:1000", "\(outcome.result)")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(numbers(await call("cad_flat", ["part": "strip"]).result["size"]).first == 3_000_000, "the numbers do not need a sheet")
        await builder.stop()
    }
}

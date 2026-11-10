import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_import` brings a STEP file in as CAD parts; the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADImportToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox
    private let folder: URL

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    private static let block = CADRecipe(features: [
        .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
    ])
    private static let pin = CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)])
    private static let blockVolume = (40 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10) / 1e9
    private static let pinVolume = Double.pi * 3 * 3 * 30 / 1e9

    /// A STEP file written by another program: a block, and a pin 6 mm across standing in its hole at (20, 10).
    private func writeUnit() async throws -> URL {
        let engine = CADEngine()
        defer { Task { await engine.stop() } }
        let file = folder.appendingPathComponent("unit.step")
        let parts = [
            CADAssemblyPart(name: "block", step: try await engine.run(Self.block).step),
            CADAssemblyPart(name: "pin", step: try await engine.run(Self.pin).step, pose: CADPose(position: [0.02, 0.01, 0])),
        ]
        _ = try await engine.assemble(parts, mates: [], export: file)
        return file
    }

    /// A STEP file of one solid.
    private func writePlate() async throws -> URL {
        let engine = CADEngine()
        defer { Task { await engine.stop() } }
        let file = folder.appendingPathComponent("plate.step")
        try FileManager.default.copyItem(at: try await engine.run(Self.block).step, to: file)
        return file
    }

    /// Where a part stands in its parent's frame, in metres; NaN where it has no such number.
    private func place(_ id: String) -> SIMD3<Double> {
        func number(_ key: ParamKey) -> Double {
            guard case .number(let value)? = store.graph.value(of: ComponentID(id), key: key, registry: store.registry) else { return .nan }
            return value
        }
        return SIMD3(number("x"), number("y"), number("z"))
    }

    private func rows(_ outcome: ToolOutcome) -> [String: JSONValue] {
        var found: [String: JSONValue] = [:]
        if case .array(let list)? = outcome.result["parts"] {
            for case .object(let row) in list { if let id = row["id"]?.string { found[id] = .object(row) } }
        }
        return found
    }

    @Test func aFileOfSeveralSolidsBecomesAGroupOfParts() async throws {
        let file = try await writeUnit()
        let outcome = await call("cad_import", ["path": .string(file.path)])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["imported"] == "unit" && outcome.result["file"] == .string(file.path), "\(outcome.result)")
        #expect(outcome.edits.count == 1, "one undo takes the whole import back")

        let graph = store.graph
        #expect(graph.components["unit"]?.kind == "group")
        for id in ["block", "pin"] {
            let part = try #require(graph.components[ComponentID(id)], "\(id) is a part")
            #expect(part.kind == CADPart.kind && part.parent == "unit")
            let recipe = try CADPart.recipe(of: part)
            #expect(recipe.features.count == 1 && recipe.features[0].kind == .import && recipe.features[0].id == "body")
            #expect(CADSources.shared.data(try #require(recipe.files.first)) != nil, "the file is kept for the project")
        }
        #expect(simd_length(place("pin") - [0.02, 0.01, 0]) < 1e-9 && simd_length(place("block")) < 1e-9, "each stands where the file stands it")

        let shown = rows(outcome)
        #expect(Set(shown.keys) == ["unit", "block", "pin"], "\(shown.keys.sorted())")
        let pin = try #require(shown["pin"]?["solid"])
        #expect(abs((pin["volume"]?.number ?? 0) / Self.pinVolume - 1) < 1e-3 && pin["valid"] == true, "\(pin)")
        let block = try #require(shown["block"]?["solid"])
        #expect(abs((block["volume"]?.number ?? 0) / Self.blockVolume - 1) < 1e-3, "\(block)")
        let key = try #require(ShapeKinds.cadPartKey(of: "pin", in: graph, registry: store.registry))
        #expect(MeshStore.shared.report(key) != nil, "the wind tunnel gets its mesh")
        await builder.stop()
    }

    @Test func aFileOfOneSolidBecomesOnePartWhereNewPartsGo() async throws {
        let file = try await writePlate()
        let outcome = await call("cad_import", ["path": .string(file.path), "id": "slab", "name": "Slab"])
        #expect(outcome.result["error"] == nil && outcome.result["imported"] == "slab", "\(outcome.result)")
        let slab = try #require(store.graph.components["slab"])
        #expect(slab.kind == CADPart.kind && slab.name == "Slab" && slab.parent == "tunnel")
        #expect(store.graph.components.values.allSatisfy { $0.kind != "group" }, "no group for a single solid")
        let solid = try #require(rows(outcome)["slab"]?["solid"])
        #expect(abs((solid["volume"]?.number ?? 0) / Self.blockVolume - 1) < 1e-3, "\(solid)")

        // Without a name it is named after its file, not after what the file calls the solid.
        let named = await call("cad_import", ["path": .string(file.path)])
        #expect(named.result["imported"] == "plate" && store.graph.components["plate"]?.name == "plate", "\(named.result)")
        await builder.stop()
    }

    @Test func anImportedPartTakesTheStepsAfterIt() async throws {
        let file = try await writePlate()
        _ = await call("cad_import", ["path": .string(file.path), "id": "plate"])
        let drilled = await call(
            "cad_edit",
            [
                "ops": [
                    ["op": "addFeature", "part": "plate", "feature": ["kind": "cylinder", "id": "hole", "radius": 2, "height": 10, "at": [5, 5, 0]]],
                    ["op": "addFeature", "part": "plate", "feature": ["kind": "cut", "id": "drilled", "base": "body", "tool": "hole"]],
                ]
            ])
        #expect(drilled.result["error"] == nil, "\(drilled.result)")
        let solid = try #require(rows(drilled)["plate"]?["solid"])
        let expected = (40 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10 - Double.pi * 4 * 10) / 1e9
        #expect(abs((solid["volume"]?.number ?? 0) / expected - 1) < 1e-3, "\(solid)")

        let before = store.graph
        let rewritten = await call("cad_edit", ["ops": [["op": "editFeature", "part": "plate", "feature": "body", "set": ["id": "other"]]]])
        #expect(rewritten.result["error"]?.string?.contains("import is made by cad_import") == true, "\(rewritten.result)")
        #expect(store.graph == before)
        await builder.stop()
    }

    @Test func aSecondImportNeverTakesAnIdThatIsInUse() async throws {
        let file = try await writeUnit()
        _ = await call("cad_import", ["path": .string(file.path)])
        let again = await call("cad_import", ["path": .string(file.path), "parent": "unit"])
        #expect(again.result["error"] == nil, "\(again.result)")
        let ids = store.graph.components.keys.map(\.raw)
        #expect(ids.count == Set(ids).count && store.graph.components.values.filter { $0.kind == CADPart.kind }.count == 4, "\(ids.sorted())")
        let second = try #require(again.result["imported"]?.string)
        #expect(second != "unit" && store.graph.components[ComponentID(second)]?.parent == "unit", "inside the group it was told to go in")
        await builder.stop()
    }

    @Test func whatCannotBeImportedIsNamedAndNothingIsTouched() async throws {
        let before = store.graph
        func said(_ path: String) async -> String? { await call("cad_import", ["path": .string(path)]).result["error"]?.string }
        #expect(await said("unit.step") == "path must be absolute, like /Users/you/Desktop/unit.step")
        #expect(await said(folder.appendingPathComponent("unit.iges").path) == "path must end in .step or .stp")
        let ghost = folder.appendingPathComponent("ghost.step").path
        #expect(await said(ghost) == "no file at \(ghost)")

        let junk = folder.appendingPathComponent("junk.step")
        try Data("this is no STEP file".utf8).write(to: junk)
        #expect(await said(junk.path)?.hasPrefix("junk.step: ") == true)

        let sheet = folder.appendingPathComponent("sheet.step"), script = folder.appendingPathComponent("sheet.py")
        try Data("import FreeCAD, Part\nPart.makePlane(10, 10).exportStep(\"\(sheet.path)\")\n".utf8).write(to: script)
        let writer = Process()
        writer.executableURL = CADEngine.defaultApp.appendingPathComponent("Contents/Resources/bin/freecadcmd")
        writer.arguments = [script.path]
        writer.standardOutput = FileHandle.nullDevice
        writer.standardError = FileHandle.nullDevice
        try writer.run()
        writer.waitUntilExit()
        try #require(FileManager.default.fileExists(atPath: sheet.path), "FreeCAD wrote a surface")
        #expect(await said(sheet.path) == "sheet.step holds no solids; only solids can be imported, not surfaces or curves")

        let plate = try await writePlate()
        let ghostParent = await call("cad_import", ["path": .string(plate.path), "parent": "ghost"])
        #expect(ghostParent.result["error"]?.string?.hasPrefix("no component ghost") == true)
        #expect(store.graph == before)
        await builder.stop()
    }
}

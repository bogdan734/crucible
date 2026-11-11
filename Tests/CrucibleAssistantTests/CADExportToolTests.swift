import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_export` writes what FreeCAD built as a STEP file; the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADExportToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox
    private let folder: URL

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    /// What a STEP file holds, read by an engine of its own.
    private func solids(in file: URL) async throws -> [CADImportedPart] {
        let engine = CADEngine()
        defer { Task { await engine.stop() } }
        return try await engine.inspectSTEP(file)
    }

    /// A block 40 x 20 x 10 mm with a 6.4 mm hole at (20, 10), and a pin 6 mm across, 30 mm long, standing in the hole.
    private func assembleThePin() async {
        let block: JSONValue = [
            "id": "block",
            "features": [
                ["kind": "box", "id": "body", "size": [40, 20, 10]],
                ["kind": "cylinder", "id": "bore", "radius": 3.2, "height": 10, "at": [20, 10, 0]],
                ["kind": "cut", "id": "block", "base": "body", "tool": "bore"],
            ],
        ]
        let pin: JSONValue = ["id": "pin", "features": [["kind": "cylinder", "id": "pin", "radius": 3, "height": 30]]]
        let mates: JSONValue = [
            ["kind": "concentric", "a": ["part": "block", "axis": "z"], "b": ["part": "pin", "axis": "z"]],
            ["kind": "coincident", "a": ["part": "block", "face": "bottom"], "b": ["part": "pin", "face": "bottom"], "flush": true],
        ]
        let outcome = await call("cad_assemble", ["id": "unit", "parts": [block, pin], "ground": "block", "mates": mates])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    @Test func anAssemblyIsWrittenWithItsPartsWhereTheyStand() async throws {
        await assembleThePin()
        let file = folder.appendingPathComponent("unit.step")
        let outcome = await call("cad_export", ["part": "unit", "path": .string(file.path)])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["exported"] == .string(file.path) && outcome.result["parts"] == 2, "\(outcome.result)")
        #expect(outcome.edits.isEmpty, "the model is not touched")

        let read = try await solids(in: file)
        #expect(Set(read.map(\.name)) == ["block", "pin"], "\(read.map(\.name))")
        let pin = try #require(read.first { $0.name == "pin" })
        #expect(abs(pin.volume - Double.pi * 3 * 3 * 30 / 1e9) < 1e-12, "\(pin.volume)")
        // The pin stands in the hole at (20, 10) mm of the block, its foot level with the block's.
        #expect(simd_length(pin.bounds.min - [0.017, 0.007, 0]) < 1e-6 && simd_length(pin.bounds.max - [0.023, 0.013, 0.03]) < 1e-6, "\(pin.bounds)")
        await builder.stop()
    }

    @Test func aPartIsWrittenAsItsOwnSolid() async throws {
        await assembleThePin()
        let file = folder.appendingPathComponent("block.stp")
        let outcome = await call("cad_export", ["part": "block", "path": .string(file.path)])
        #expect(outcome.result["error"] == nil && outcome.result["parts"] == 1, "\(outcome.result)")
        let read = try await solids(in: file)
        #expect(read.count == 1 && abs(read[0].volume - (40 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10) / 1e9) < 1e-12, "\(read)")
        await builder.stop()
    }

    @Test func aPartIsWrittenAsAnStlForASlicer() async throws {
        await assembleThePin()
        let file = folder.appendingPathComponent("block.stl")
        let outcome = await call("cad_export", ["part": "block", "path": .string(file.path)])
        #expect(outcome.result["error"] == nil && outcome.result["parts"] == 1 && outcome.result["exported"] == .string(file.path), "\(outcome.result)")
        #expect(outcome.edits.isEmpty, "the model is not touched")
        let bytes = try #require(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let triangles = try #require(outcome.result["triangles"]?.number)
        #expect(bytes == 84 + 50 * Int(triangles) && outcome.result["bytes"] == .number(Double(bytes)), "\(outcome.result): \(bytes) bytes")
        let mesh = try MeshImport.load(file)
        #expect(simd_distance(mesh.bounds.size, [40, 20, 10]) < 1e-4, "\(mesh.bounds.size): the block alone, in millimetres")
        #expect(mesh.report().isClosed, "\(mesh.report())")
        await builder.stop()
    }

    @Test func aGroupOfPartsAndWhatIsNoPartAreNotWrittenAsAnStl() async throws {
        await assembleThePin()
        let file = folder.appendingPathComponent("unit.stl")
        func said(_ part: String) async -> String? { await call("cad_export", ["part": .string(part), "path": .string(file.path)]).result["error"]?.string }
        #expect(await said("unit") == "unit is a group: an STL holds one CAD part, and a group of parts is written as STEP")
        #expect(await said("tunnel") == "tunnel is a wind_tunnel: an STL holds one CAD part, and a group of parts is written as STEP")
        #expect(!FileManager.default.fileExists(atPath: file.path))
        await builder.stop()
    }

    @Test func whatCannotBeWrittenIsNamedAndNothingIsTouched() async throws {
        await assembleThePin()
        let before = store.graph
        let file = folder.appendingPathComponent("unit.step")
        func said(_ arguments: JSONValue) async -> String? { await call("cad_export", arguments).result["error"]?.string }
        #expect(await said(["part": "unit", "path": "unit.step"]) == "path must be absolute, like /Users/you/Desktop/unit.step")
        #expect(await said(["part": "unit", "path": .string(folder.appendingPathComponent("unit.iges").path)]) == "path must end in .step, .stp or .stl")
        #expect(
            await said(["part": "unit", "path": .string(folder.appendingPathComponent("no/unit.step").path)])
                == "the folder \(folder.appendingPathComponent("no").path) does not exist")
        #expect(await said(["part": "ghost", "path": .string(file.path)])?.hasPrefix("no component ghost") == true)
        #expect(await said(["part": "tunnel", "path": .string(file.path)]) == "tunnel is a wind_tunnel; export a CAD part, or a group of CAD parts")

        try Data("old".utf8).write(to: file)
        #expect(await said(["part": "unit", "path": .string(file.path)]) == "\(file.path) exists; give overwrite: true to replace it")
        #expect(try Data(contentsOf: file) == Data("old".utf8), "the file is as it was")
        let replaced = await call("cad_export", ["part": "unit", "path": .string(file.path), "overwrite": true])
        #expect(replaced.result["error"] == nil, "\(replaced.result)")
        #expect(try Data(contentsOf: file).count > 100, "the STEP file took its place")
        #expect(store.graph == before)
        await builder.stop()
    }
}

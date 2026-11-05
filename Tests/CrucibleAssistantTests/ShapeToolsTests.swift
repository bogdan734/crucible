import CrucibleCore
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite(.serialized) struct ShapeToolsTests {
    /// A project with one box, "body", a part library in a fresh folder, and a tool box over them.
    private func project() throws -> (ProjectStore, ToolBox, URL) {
        let store = ProjectStore(registry: ShapeKinds.registry)
        try store.apply(.add(Component(id: "body", kind: "box", name: "Кузов")), origin: .user)
        let folder = FileManager.default.temporaryDirectory.appending(path: "crucible-parts-\(UUID().uuidString)")
        return (store, ToolBox(store: store, presets: ShapePresets.all, library: PartLibrary(folder: folder), runner: nil), folder)
    }

    private func call(_ tools: ToolBox, _ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ store: ProjectStore, _ id: ComponentID, _ key: ParamKey) -> Double? {
        guard case .number(let value)? = store.graph.value(of: id, key: key, registry: store.registry) else { return nil }
        return value
    }

    @Test func shapesGoInsideShapes() async throws {
        let (store, tools, _) = try project()
        let hole = await call(tools, "add_component", ["kind": "cylinder", "parent": "body", "values": ["mode": "cut"]])
        let id = ComponentID(try #require(hole["id"]?.string))
        #expect(store.graph.components[id]?.parent == "body" && store.graph.components[id]?.values["mode"] == .choice("cut"))
        #expect(store.graph.components[id]?.name == "Цилиндр 1")
    }

    /// A wing whose span follows its chord through a parameter of its own.
    @Test func wingWithChordByFormula() async throws {
        let (store, tools, _) = try project()
        let wing = ComponentID(try #require(await call(tools, "add_component", ["kind": "naca_wing"])["id"]?.string))
        #expect(await call(tools, "add_parameter", ["component": .string(wing.raw), "name": "aspect", "unit": "1", "value": "8"])["error"] == nil)
        #expect(await call(tools, "set_formula", ["component": .string(wing.raw), "key": "span", "formula": "chord * aspect"])["error"] == nil)
        _ = await call(tools, "set_parameter", ["component": .string(wing.raw), "key": "chord", "value": "0.5 m"])
        #expect(abs((number(store, wing, "span") ?? 0) - 4) < 1e-9)
        #expect(await call(tools, "set_formula", ["component": .string(wing.raw), "key": "span", "formula": "chord * nope"])["error"] != nil)
    }

    @Test func moveComponentChangesParent() async throws {
        let (store, tools, _) = try project()
        let id = ComponentID(try #require(await call(tools, "add_component", ["kind": "sphere", "parent": "body"])["id"]?.string))
        #expect(await call(tools, "move_component", ["component": .string(id.raw)])["error"] == nil)
        #expect(store.graph.components[id]?.parent == nil)
        #expect(await call(tools, "move_component", ["component": .string(id.raw), "parent": "body"])["error"] == nil)
        #expect(store.graph.components[id]?.parent == "body")
    }

    @Test func editProfileSetsTheSketch() async throws {
        let (store, tools, _) = try project()
        let id = ComponentID(try #require(await call(tools, "add_component", ["kind": "extrude"])["id"]?.string))
        let result = await call(
            tools, "edit_profile",
            ["component": .string(id.raw), "points": [[0, 0], [100, 0], [100, 50], [0, 50]], "unit": "mm", "smooth": true])
        #expect(result["error"] == nil)
        #expect(store.graph.components[id]?.values["profile"] == .points([[0, 0], [0.1, 0], [0.1, 0.05], [0, 0.05]]))
        #expect(store.graph.components[id]?.values["smooth"] == .flag(true))
        #expect(await call(tools, "edit_profile", ["component": .string(id.raw), "points": [[0, 0]]])["error"] != nil)
    }

    @Test func importMeshAddsANode() async throws {
        let (store, tools, folder) = try project()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let corners: [[Double]] = [[0, 0, 0], [100, 0, 0], [0, 100, 0], [0, 0, 100]]
        var stl = "solid tetra\n"
        for face in [[0, 2, 1], [0, 1, 3], [0, 3, 2], [1, 2, 3]] {
            stl += "facet normal 0 0 0\nouter loop\n"
            for corner in face { stl += "vertex \(corners[corner][0]) \(corners[corner][1]) \(corners[corner][2])\n" }
            stl += "endloop\nendfacet\n"
        }
        let file = folder.appending(path: "tetra.stl")
        try (stl + "endsolid tetra\n").write(to: file, atomically: true, encoding: .utf8)
        let result = await call(tools, "import_mesh", ["path": .string(file.path)])
        let id = ComponentID(try #require(result["id"]?.string))
        #expect(store.graph.components[id]?.kind == "mesh" && store.graph.components[id]?.name == "tetra.stl")
        #expect(await call(tools, "import_mesh", ["path": "/nonexistent/x.stl"])["error"] != nil)
    }

    @Test func saveAndInsertPart() async throws {
        let (store, tools, _) = try project()
        _ = await call(tools, "add_component", ["kind": "cylinder", "parent": "body", "values": ["mode": "cut"]])
        #expect(await call(tools, "save_part", ["component": "body", "name": "Кузов с дыркой"])["error"] == nil)
        let inserted = await call(tools, "insert_part", ["name": "Кузов с дыркой"])
        let root = ComponentID(try #require(inserted["root"]?.string))
        #expect(root != "body" && store.graph.components[root]?.kind == "box")
        #expect(store.graph.components.values.contains { $0.parent == root && $0.kind == "cylinder" })
        #expect(await call(tools, "insert_part", ["name": "нет такой"])["error"] != nil)
    }
}

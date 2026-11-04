import Foundation
import Testing

@testable import CrucibleCore

@MainActor @Suite struct PartLibraryTests {
    let registry = Fixtures.registry

    /// A plenum "wing1" with its own chord, an engine under it whose bore follows the chord, and an outside gearbox
    /// whose ratio the engine's compression ratio reads.
    private func model() throws -> ModelGraph {
        var graph = ModelGraph()
        let steps: [Command] = [
            .add(Component(id: "gearbox", kind: "gearbox", name: "G")),
            .add(Component(id: "wing1", kind: "plenum", name: "Крыло")),
            .addParameter("wing1", CustomParameter(key: "chord", name: "хорда", unit: "m", value: 0.5)),
            .add(Component(id: "spar", kind: "engine", name: "Лонжерон", parent: "wing1")),
            .setFormula("spar", "bore", Formula("wing1.chord * 0.1")),
            .setFormula("spar", "compressionRatio", Formula("gearbox.ratio * 3")),
        ]
        for step in steps { graph = try graph.applying(step, registry: registry).graph }
        return graph
    }

    private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "parts-\(UUID().uuidString)") }

    @Test func saveInsertRoundTrip() throws {
        let graph = try model()
        let library = PartLibrary(folder: folder())
        defer { try? FileManager.default.removeItem(at: library.folder) }
        try library.save(PartFile("wing1", of: graph, name: "Крыло с лонжероном", registry: registry))
        let part = try #require(try library.list().first)
        #expect(part.name == "Крыло с лонжероном" && part.components.map(\.id) == ["wing1", "spar"])

        let (command, root) = PartLibrary.insertion(part, under: nil, into: graph)
        let inserted = try graph.applying(command, registry: registry).graph
        #expect(root == "plenum1")
        let spar = try #require(inserted.components.values.first { $0.parent == root })
        #expect(spar.id == "engine1")
        #expect(inserted.value(of: spar.id, key: "bore", registry: registry) == .number(0.05))
        #expect(inserted.components[root]?.custom.map(\.key) == ["chord"])
    }

    @Test func formulasRemapped() throws {
        let graph = try model()
        let part = try PartFile("wing1", of: graph, name: "Крыло", registry: registry)
        let (command, root) = PartLibrary.insertion(part, under: nil, into: graph)
        var inserted = try graph.applying(command, registry: registry).graph
        #expect(inserted.components["engine1"]?.formulas["bore"] == Formula("plenum1.chord * 0.1"))
        inserted = try inserted.applying(.set(root, "chord", .number(1)), registry: registry).graph
        #expect(inserted.value(of: "engine1", key: "bore", registry: registry) == .number(0.1))
        #expect(inserted.value(of: "spar", key: "bore", registry: registry) == .number(0.05), "the original keeps its own chord")
    }

    @Test func outsideReferencesBecomeNumbers() throws {
        let part = try PartFile("wing1", of: try model(), name: "Крыло", registry: registry)
        let spar = try #require(part.components.first { $0.id == "spar" })
        #expect(spar.formulas["compressionRatio"] == nil && spar.values["compressionRatio"] == .number(9))
        #expect(spar.formulas["bore"] != nil)
    }

    @Test func insertUndoesInOneStep() throws {
        let store = ProjectStore(registry: registry, graph: try model())
        let before = store.graph
        let part = try PartFile("wing1", of: store.graph, name: "Крыло", registry: registry)
        try store.apply(PartLibrary.insertion(part, under: "gearbox", into: store.graph).command, origin: .user)
        #expect(store.graph.components.count == before.components.count + 2)
        #expect(store.undo())
        #expect(store.graph == before)
    }
}

import CrucibleCore
import CrucibleGeometry
import Testing

@testable import CrucibleAssistant

@MainActor @Suite struct PromptTests {
    private func store() throws -> ProjectStore {
        let store = ProjectStore(registry: ShapeKinds.registry)
        try store.apply(.add(Component(id: "body", kind: "box", name: "Кузов")), origin: .user)
        return store
    }

    @Test func statesTheAxesAndTheFloor() throws {
        let system = Prompt.system(for: try store())
        #expect(system.contains(ToolBox.worldFrame))
        #expect(system.contains("z = 0.5"), "a worked example of standing on the floor")
    }

    /// Every tool the prompt tells the model to use is a tool it has.
    @Test func namesOnlyRealTools() throws {
        let store = try store()
        let system = Prompt.system(for: store)
        let real = Set(ToolBox(store: store, presets: [], library: nil, runner: nil).specs.map(\.name))
        let named = Set(system.split(separator: "`").enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) })
        // `place` is a word of build and edit, not a tool of its own.
        let tools = named.filter { $0.allSatisfy { $0.isLowercase || $0 == "_" } }.subtracting(["place"])
        #expect(tools.isSuperset(of: ["scene", "section", "build", "edit"]), "\(tools)")
        #expect(tools.isSubset(of: real), "\(tools.subtracting(real))")
    }
}

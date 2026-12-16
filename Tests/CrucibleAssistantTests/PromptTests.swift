import CrucibleCAD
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
        #expect(system.contains("`estimate` guesses one from the project's runs"), "the fast model is offered as a guess, not a run")
        #expect(system.contains("use `optimize`") && system.contains("about 18 runs"), "a search is offered for the best values, with its cost")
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

    /// The CAD rule is told only where the CAD tools are offered, and it names those.
    @Test func tellsTheCADRuleOnlyWhereTheToolsAre() throws {
        let store = try store()
        #expect(!Prompt.system(for: store).contains("cad_build"))
        let system = Prompt.system(for: store, cad: true)
        let real = Set(ToolBox(store: store, presets: [], library: nil, runner: nil, cad: CADPartBuilder()).specs.map(\.name))
        let named = Set(system.split(separator: "`").enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) })
        #expect(named.isSuperset(of: ["cad_build", "cad_edit", "cad_assemble", "cad_export", "cad_import", "cad_drawing", "cad_flat", "cad_print", "cad_stress", "cad_heat", "cad_wear", "cad_modes"]))
        #expect(named.filter { $0.allSatisfy { $0.isLowercase || $0 == "_" } }.subtracting(["place"]).isSubset(of: real))
        // What a drawing and the standard parts can do is said, so that a request for them is not answered with boxes and cylinders.
        for phrase in [
            "a key step", "a bearing step", "head socket", "exploded {axis, factor}", "fits: {", "paper A3 or A2",
            "A drawing or a photo of a part attached to the message", "name what you cannot read",
        ] {
            #expect(system.contains(phrase), "the CAD rule says \(phrase)")
        }
    }
}

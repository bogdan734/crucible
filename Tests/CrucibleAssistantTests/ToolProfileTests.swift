import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// The core of the tools, for a model with a small window or a free tier: what it holds, that it is a part of all of them, and that it
/// stays small.
@MainActor @Suite struct ToolProfileTests {
    private func box(_ profile: ToolProfile) -> (ToolBox, ProjectStore) {
        let store = ProjectStore(registry: ShapeKinds.registry)
        return (ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil, cad: CADPartBuilder(), profile: profile), store)
    }

    @Test func theCoreHoldsTheToolsThatFindSetBuildEditMeasureAndRunAndNoCADEvenWhereFreeCADIsAtHand() {
        let (core, store) = box(.core)
        let names = core.specs.map(\.name)
        #expect(names.count == 24 && Set(names).count == 24, "\(names)")
        #expect(Set(names).isSuperset(of: ["find_parameters", "set_parameter", "build", "edit", "scene", "section", "run", "compare_runs", "explain", "undo"]))
        #expect(names.allSatisfy { !$0.hasPrefix("cad_") } && core.cad == nil)
        #expect(!Prompt.system(for: store, cad: core.cad != nil).contains("cad_build"), "the prompt does not tell of tools that are not offered")
    }

    @Test func allOfThemIsTheCoreAndMoreAndTheCoreStaysSmall() {
        let (all, _) = box(.all), (core, _) = box(.core)
        #expect(Set(core.specs.map(\.name)).isSubset(of: Set(all.specs.map(\.name))) && all.specs.count > core.specs.count + 20)
        func size(_ box: ToolBox) -> Int {
            box.specs.reduce(0) { $0 + $1.name.count + $1.description.count + ((try? JSONEncoder().encode($1.parameters))?.count ?? 0) }
        }
        // A free tier takes a few thousand tokens: the core is under 20 000 characters (about 5 000 tokens) however the tools grow.
        #expect(size(core) < 20_000 && size(all) > 5 * size(core), "\(size(core)) of \(size(all)) characters")
    }

    @Test func theNineAreTheCoreMinusEverythingButFindSetAddBuildEditAndLookAndFitAFreeTierOf16000Characters() {
        let (mini, store) = box(.mini), (core, _) = box(.core)
        let names = mini.specs.map(\.name)
        #expect(Set(names) == ["find_parameters", "get_component", "set_parameter", "add_component", "build", "edit", "scene", "explain", "undo"] && names.count == 9)
        #expect(Set(names).isSubset(of: Set(core.specs.map(\.name))) && mini.cad == nil)
        let size = mini.specs.reduce(0) { $0 + $1.name.count + $1.description.count + ((try? JSONEncoder().encode($1.parameters))?.count ?? 0) }
        // The tools, the prompt and room for a project's tree and a few turns stay within what the smallest free window takes.
        #expect(size + Prompt.system(for: store).count < 9_000, "\(size) characters of tools")
    }
}

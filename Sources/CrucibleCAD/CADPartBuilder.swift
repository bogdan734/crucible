import CrucibleCore
import CrucibleGeometry
import Foundation

/// Turns CAD parts into meshes the wind tunnel can voxelize. The mesh of a part is filed in `MeshStore` under the key of
/// its recipe and numbers (`ShapeKinds.cadPartKey`), so the shape compiler finds it without asking the model for a hash.
public final class CADPartBuilder: Sendable {
    let engine: CADEngine

    public init(engine: CADEngine = CADEngine()) { self.engine = engine }

    /// Stops the engine; the next build starts a new one.
    public func stop() async { await engine.stop() }

    /// Builds the part as `graph` describes it and files its mesh. The model is not touched.
    @discardableResult
    public func build(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) async throws -> CADResult {
        guard let key = ShapeKinds.cadPartKey(of: id, in: graph, registry: registry) else { throw CADPartError.parameterDoesNotEvaluate(id) }
        let result = try await engine.run(try CADPart.engineRecipe(of: id, in: graph, registry: registry))
        if MeshStore.shared.report(key) == nil {
            let hash = try MeshStore.shared.add(data: try Data(contentsOf: result.stl), name: "\(key).stl")
            MeshStore.shared.alias(key, to: hash)
        }
        return result
    }

    /// True when the engine has built the part as `graph` describes it, so that building it again costs nothing.
    public func isBuilt(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) async -> Bool {
        guard let recipe = try? CADPart.engineRecipe(of: id, in: graph, registry: registry) else { return false }
        return await engine.hasBuilt(recipe)
    }

    /// `sketch` solved with the part's own numbers, for the names its formulas use. The solid is not built and the model is not
    /// touched, so a sketch half drawn can be looked at.
    public func solve(_ sketch: CADSketch, of part: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) async throws -> CADSketchSolution {
        guard let numbers = ShapeKinds.cadNumbers(of: part, in: graph, registry: registry) else { throw CADPartError.parameterDoesNotEvaluate(part) }
        return try await engine.solve(sketch, parameters: numbers.mapValues { .number($0) })
    }

    /// Applies `command` when the part builds with it: all or nothing, and a failed build names its feature and leaves
    /// the model as it was. The change is one undo step.
    @MainActor
    @discardableResult
    public func apply(_ command: Command, to part: ComponentID, in store: ProjectStore, origin: Origin) async throws -> CADResult {
        let candidate = try store.graph.applying(command, registry: store.registry).graph
        let result = try await build(part, in: candidate, registry: store.registry)
        try store.apply(command, origin: origin)
        return result
    }

    /// Builds every part of `graph` whose mesh is not at hand, as after a project is opened or a change is undone to a
    /// state not built in this session. A part with no features yet has nothing to build.
    public func buildMissing(in graph: ModelGraph, registry: ComponentRegistry) async throws {
        for id in graph.components.keys.sorted() {
            guard let part = graph.components[id], part.kind == CADPart.kind, !(try CADPart.recipe(of: part)).features.isEmpty,
                let key = ShapeKinds.cadPartKey(of: id, in: graph, registry: registry),
                MeshStore.shared.report(key) == nil
            else { continue }
            try await build(id, in: graph, registry: registry)
        }
    }

    @MainActor
    public func buildMissing(in store: ProjectStore) async throws {
        try await buildMissing(in: store.graph, registry: store.registry)
    }
}

import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import Observation

/// What the window does with whole CAD parts: a new one, and STEP files in and out. The chat's `cad_import` and `cad_export` do
/// the same through the same `CADImportPlan` and `CADPartBuilder.exportSTEP`.
@MainActor @Observable
public final class CADPartsModel {
    public enum Outcome: Equatable, Sendable {
        /// What was imported (the part, or the group of several) or written.
        case done(ComponentID)
        case rejected(String)
    }

    private let store: ProjectStore
    private let builder: CADPartBuilder?
    /// True while a part is being made, or a file is being read or written.
    public private(set) var busy = false

    /// `builder` is nil where FreeCAD is not installed, and then no part can be made and no file can be read or written.
    public init(store: ProjectStore, builder: CADPartBuilder?) {
        self.store = store
        self.builder = builder
    }

    /// A new part that is a cube of 20 mm to build on, placed as the toolbar places any new shape: in `parent` when it is a
    /// shape, else beside it (the tunnel when nil). One undo takes it back.
    public func newPart(into parent: ComponentID?) async -> Outcome {
        await exclusively { builder in
            do {
                let (added, id) = ShapePlacement.addition(kind: CADPart.kind, into: parent, graph: store.graph)
                guard case .add(var part) = added else { preconditionFailure("a new shape is an addition") }
                part.values["recipe"] = .text(try CADPart.text(of: CADPartRecipe(features: [.box("body", size: [20, 20, 20])])))
                try await builder.apply(.add(part), to: id, in: store, origin: .user)
                return .done(id)
            } catch {
                return .rejected(CADMessage.describe(error))
            }
        }
    }

    /// The solids of the file become parts, in `parent` when it is a shape and else beside it (the tunnel when nil). They are
    /// built before anything is kept, so a solid FreeCAD cannot build leaves the model as it was; one undo takes it all back.
    public func importSTEP(_ file: URL, into parent: ComponentID?) async -> Outcome {
        await exclusively { builder in
            let shown = file.lastPathComponent
            do {
                let solids = try await builder.importSTEP(file)
                guard !solids.isEmpty else { return .rejected("\(shown): в файле нет тел; берутся только тела, не поверхности и не кривые") }
                guard solids.count <= CADImportPlan.maxSolids else {
                    return .rejected("\(shown): в файле \(solids.count) тел, за раз берётся не больше \(CADImportPlan.maxSolids)")
                }
                let plan = try CADImportPlan(
                    solids, file: file.deletingPathExtension().lastPathComponent, id: nil, name: nil, parent: parent,
                    graph: store.graph, registry: store.registry)
                for id in plan.parts { try await builder.build(id, in: plan.graph, registry: store.registry) }
                try store.apply(plan.command, origin: .user)
                return .done(plan.top)
            } catch {
                return .rejected("\(shown): \(CADMessage.describe(error))")
            }
        }
    }

    /// Writes a CAD part, or the CAD parts of a group where they stand, as a STEP file; the save panel has already asked about
    /// replacing a file that is there.
    public func exportSTEP(_ id: ComponentID, to file: URL) async -> Outcome {
        await exclusively { builder in
            do {
                try await builder.exportSTEP(id, in: store.graph, registry: store.registry, to: file)
                return .done(id)
            } catch {
                return .rejected(CADMessage.describe(error))
            }
        }
    }

    /// Writes one CAD part as an STL file for a 3D printer's slicer; the save panel has already asked about replacing a file that
    /// is there.
    public func exportSTL(_ id: ComponentID, to file: URL) async -> Outcome {
        await exclusively { builder in
            do {
                try await builder.exportSTL(id, in: store.graph, registry: store.registry, to: file)
                return .done(id)
            } catch {
                return .rejected(CADMessage.describe(error))
            }
        }
    }

    /// One piece of work at a time: two that started from the same model would let the second undo the first.
    private func exclusively(_ work: (CADPartBuilder) async -> Outcome) async -> Outcome {
        guard let builder else { return .rejected(CADMessage.noEngine) }
        guard !busy else { return .rejected("Идёт другая работа с деталями") }
        busy = true
        defer { busy = false }
        return await work(builder)
    }
}

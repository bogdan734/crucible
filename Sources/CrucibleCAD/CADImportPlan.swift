import CrucibleCore
import CrucibleGeometry
import Foundation

/// The commands that bring the solids of a STEP file into a model: one part for a file of one solid, a group with a part for
/// each for a file of several. They are worked out on a copy of the model, so that each new part stands where the window puts
/// a new shape and takes an id no part has. The chat tool and the window both import this way.
public struct CADImportPlan {
    /// A file with more solids than this is not taken: it would make a part for each.
    public static let maxSolids = 100

    /// One batch, so one undo takes the whole import back.
    public let command: Command
    /// The model with the import in it, to build the parts on before anything is kept.
    public let graph: ModelGraph
    /// The part of a file of one solid, or the group of several.
    public let top: ComponentID
    /// The CAD parts, in the order of the file.
    public let parts: [ComponentID]

    /// `file` is the name of the file without its extension. It names the part, or the group, unless `id` and `name` do: the
    /// names inside files ("Open CASCADE STEP translator 6.3 9") are no help. A part of a group takes the name of its solid
    /// and stands where the file stands it; a lone one goes where a new part goes, turned as the file turns it, since where
    /// it stood in the file's world means nothing here.
    public init(
        _ solids: [CADImportedSolid], file: String, id: String?, name: String?, parent: ComponentID?, graph: ModelGraph,
        registry: ComponentRegistry
    ) throws {
        var working = graph
        var commands: [Command] = []

        func add(
            _ kind: String, id requested: String, name: String, parent: ComponentID?, solid: CADImportedSolid? = nil, standing: Bool = false
        ) throws -> ComponentID {
            let base = ModelGraph.slug(requested)
            let id = base.isEmpty ? working.freshID(prefix: kind) : working.uniqueID(base)
            guard case .add(let start) = ShapePlacement.addition(kind: kind, into: parent, graph: working).command else {
                preconditionFailure("a new shape is an addition")
            }
            var values = start.values
            if let solid {
                values["recipe"] = .text(try CADPart.text(of: solid.recipe))
                let turn = solid.pose.rotation, spot = solid.pose.position
                for (key, number) in [("rx", turn.x), ("ry", turn.y), ("rz", turn.z)] { values[ParamKey(key)] = .number(number) }
                if standing {
                    for (key, number) in [("x", spot.x), ("y", spot.y), ("z", spot.z)] { values[ParamKey(key)] = .number(number) }
                }
            }
            let command = Command.add(Component(id: id, kind: kind, name: name, parent: start.parent, values: values))
            working = try working.applying(command, registry: registry).graph
            commands.append(command)
            return id
        }

        let top: ComponentID
        var parts: [ComponentID] = []
        if let only = solids.first, solids.count == 1 {
            top = try add(CADPart.kind, id: id ?? file, name: name ?? file, parent: parent, solid: only)
            parts = [top]
        } else {
            top = try add(ShapeKinds.group.kind, id: id ?? file, name: name ?? file, parent: parent)
            for solid in solids { parts.append(try add(CADPart.kind, id: solid.name, name: solid.name, parent: top, solid: solid, standing: true)) }
        }
        self.command = .batch(commands)
        self.graph = working
        self.top = top
        self.parts = parts
    }
}

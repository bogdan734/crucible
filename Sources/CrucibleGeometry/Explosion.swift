import CrucibleCore
import simd

/// A group drawn pulled apart, to see how it goes together: each part moves away from the middle of the group along one axis,
/// the farther the farther from the middle it already stands. The model keeps its places; the view is a copy of the graph.
public struct Explosion: Equatable, Sendable {
    public var group: ComponentID
    public var axis: WorldAxis
    /// 0 is the group as it stands; 1 puts each part twice as far from the middle along the axis as it was.
    public var factor: Double

    public init(group: ComponentID, axis: WorldAxis = .x, factor: Double = 0.5) {
        self.group = group
        self.axis = axis
        self.factor = factor
    }

    /// The shapes right under a group that add to it, sorted by id: a cut or an intersection belongs to what it cuts and does not
    /// travel. Empty for a node that is not a group, and for a group with fewer than two parts, which has nothing to pull apart.
    public static func parts(of group: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> [ComponentID] {
        guard graph.components[group]?.kind == ShapeKinds.group.kind else { return [] }
        let parts = ShapeCompiler.shapes(under: group, in: graph).filter {
            graph.value(of: $0, key: "mode", registry: registry) == .choice("add")
        }
        return parts.count >= 2 ? parts : []
    }

    /// How far each part moves, world metres: `factor` times the distance of its centre from the middle of all the boxes, along the axis.
    public static func offsets(boxes: [ComponentID: AABB], axis: WorldAxis, factor: Double) -> [ComponentID: SIMD3<Double>] {
        let whole = boxes.values.reduce(AABB.empty) { $0.union($1) }
        let direction = axis.direction
        return boxes.mapValues { factor * simd_dot($0.center - whole.center, direction) * direction }
    }

    /// The graph with the parts of the group moved apart. A moved part gets its x, y and z as plain numbers, whatever formulas it
    /// had, for it is only shown there. The same graph when the group is not pulled apart.
    public func moved(_ graph: ModelGraph, registry: ComponentRegistry) throws -> ModelGraph {
        let parts = Self.parts(of: group, in: graph, registry: registry)
        guard factor != 0, !parts.isEmpty else { return graph }
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        var boxes: [ComponentID: AABB] = [:]
        for part in parts {
            if let index = program.nodes.firstIndex(of: part), !program.nodeBounds[index].isEmpty { boxes[part] = program.nodeBounds[index] }
        }
        // The parts share a parent, so one frame turns every move from the world into the frame their x, y and z are measured in.
        let frame = ShapeFrame.parent(of: parts[0], in: graph, registry: registry)
        var changes: [Command] = []
        for (part, world) in Self.offsets(boxes: boxes, axis: axis, factor: factor).sorted(by: { $0.key < $1.key }) {
            let local = frame.rotation.transpose * world / frame.scale
            for (index, key) in ["x", "y", "z"].enumerated() where local[index] != 0 {
                guard case .number(let now)? = graph.value(of: part, key: ParamKey(key), registry: registry) else { continue }
                changes.append(.set(part, ParamKey(key), .number(now + local[index])))
            }
        }
        return try graph.applying(.batch(changes), registry: registry).graph
    }
}

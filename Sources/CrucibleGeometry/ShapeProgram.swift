import CrucibleCore

public enum ShapeError: Error, Equatable, Sendable {
    case unknownComponent(ComponentID)
    case notAShape(ComponentID)
    /// The registry given to the compiler does not know this shape kind.
    case unknownKind(String)
}

/// One body of a scene: a top shape node, its kind and the box around it, in world metres.
public struct ShapeBody: Sendable, Equatable {
    public let id: ComponentID
    public let kind: String
    public let bounds: AABB
}

/// Shapes compiled to Metal. The numbers live only in `parameters`, so editing a number gives the same `source`
/// and the pipelines compiled from it are reused.
///
/// The source defines `float2 scene(float3 p, const device float* P)`, the distance to the nearest body and its index,
/// and `float node_distance(uint node, float3 p, const device float* P)`, the world distance of one node in `nodes`.
public struct ShapeProgram: Sendable, Equatable {
    public let source: String
    public let parameters: [Float]
    public let bodies: [ShapeBody]
    /// Every node by the index `node_distance` takes, parents before children.
    public let nodes: [ComponentID]
    /// The box around each node's solid in world metres, by the same index as `nodes`. It ignores cuts and holds
    /// everything the node could fill, so it is wider than the solid wherever a cut or a turn leaves room.
    public let nodeBounds: [AABB]
    /// Nodes without shape children: what a click picks.
    public let leaves: [Int]
    /// Mesh nodes whose file is not loaded; they are empty in the program.
    public let missingMeshes: [ComponentID]

    public var bounds: AABB { bodies.reduce(AABB.empty) { $0.union($1.bounds) } }
}

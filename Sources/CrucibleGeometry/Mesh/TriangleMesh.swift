import simd

public struct MeshReport: Sendable, Equatable {
    public let triangles: Int
    /// Edges used by one triangle only: holes in the surface.
    public let openEdges: Int
    /// Edges shared by more than two triangles.
    public let nonManifoldEdges: Int
    public let bounds: AABB

    /// Every edge is shared by exactly two triangles: inside and outside are well defined.
    public var isClosed: Bool { openEdges == 0 && nonManifoldEdges == 0 }
}

/// Triangles over a list of points, in the file's units until scaled.
public struct TriangleMesh: Sendable, Equatable {
    public var vertices: [SIMD3<Float>]
    public var triangles: [SIMD3<UInt32>]

    public init(vertices: [SIMD3<Float>], triangles: [SIMD3<UInt32>]) {
        self.vertices = vertices
        self.triangles = triangles
    }

    public var bounds: AABB {
        vertices.reduce(AABB.empty) { box, v in box.union(AABB(min: SIMD3<Double>(v), max: SIMD3<Double>(v))) }
    }

    /// Points closer than `tolerance` of the mesh size merged, so triangles from STL files, which repeat their
    /// corners, share edges.
    public func welded(tolerance: Float = 1e-6) -> TriangleMesh {
        let size = Float(simd_length(bounds.size))
        let step = Swift.max(size * tolerance, .leastNormalMagnitude)
        var index: [SIMD3<Int32>: UInt32] = [:]
        var points: [SIMD3<Float>] = []
        var remap: [UInt32] = []
        remap.reserveCapacity(vertices.count)
        for v in vertices {
            let key = SIMD3<Int32>((v / step).rounded(.toNearestOrAwayFromZero))
            if let found = index[key] {
                remap.append(found)
            } else {
                index[key] = UInt32(points.count)
                remap.append(UInt32(points.count))
                points.append(v)
            }
        }
        let faces = triangles.map { SIMD3(remap[Int($0.x)], remap[Int($0.y)], remap[Int($0.z)]) }
            .filter { $0.x != $0.y && $0.y != $0.z && $0.x != $0.z }
        return TriangleMesh(vertices: points, triangles: faces)
    }

    /// Edge counts after welding.
    public func report() -> MeshReport {
        let mesh = welded()
        var uses: [SIMD2<UInt32>: Int] = [:]
        for t in mesh.triangles {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { uses[SIMD2(Swift.min(a, b), Swift.max(a, b)), default: 0] += 1 }
        }
        return MeshReport(
            triangles: triangles.count, openEdges: uses.values.filter { $0 == 1 }.count,
            nonManifoldEdges: uses.values.filter { $0 > 2 }.count, bounds: bounds)
    }

    public func scaled(by factor: Float) -> TriangleMesh {
        TriangleMesh(vertices: vertices.map { $0 * factor }, triangles: triangles)
    }

    /// The mesh as an ASCII STL file whose solid is named body, in the mesh's units.
    public var asciiSTL: String {
        var text = "solid body\n"
        for triangle in triangles {
            let (a, b, c) = (SIMD3<Double>(vertices[Int(triangle.x)]), SIMD3<Double>(vertices[Int(triangle.y)]), SIMD3<Double>(vertices[Int(triangle.z)]))
            let cross = simd_cross(b - a, c - a), length = simd_length(cross)
            let normal = length > 0 ? cross / length : SIMD3<Double>(0, 0, 1)
            text += "facet normal \(normal.x) \(normal.y) \(normal.z)\n outer loop\n"
            for p in [a, b, c] { text += "  vertex \(p.x) \(p.y) \(p.z)\n" }
            text += " endloop\nendfacet\n"
        }
        return text + "endsolid body\n"
    }
}

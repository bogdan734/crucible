import simd

/// Matches the vertex layout in the viewport shader: two 16-byte vectors.
public struct MeshVertex: Equatable, Sendable {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
}

public struct Mesh: Equatable, Sendable {
    public var vertices: [MeshVertex] = []
    public var indices: [UInt32] = []

    fileprivate mutating func addQuad(_ a: MeshVertex, _ b: MeshVertex, _ c: MeshVertex, _ d: MeshVertex) {
        let base = UInt32(vertices.count)
        vertices += [a, b, c, d]
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    }
}

/// Unit shapes centred on the origin with an extent of 1 in every direction; the viewport scales them.
public enum MeshBuilder {
    public static func sphere(segments: Int = 48, rings: Int = 24) -> Mesh {
        var mesh = Mesh()
        for ring in 0...rings {
            let theta = Float.pi * Float(ring) / Float(rings)
            for segment in 0...segments {
                let phi = 2 * Float.pi * Float(segment) / Float(segments)
                let normal = SIMD3(sin(theta) * cos(phi), sin(theta) * sin(phi), cos(theta))
                mesh.vertices.append(MeshVertex(position: normal * 0.5, normal: normal))
            }
        }
        let stride = UInt32(segments + 1)
        for ring in 0..<UInt32(rings) {
            for segment in 0..<UInt32(segments) {
                let a = ring * stride + segment
                let b = a + stride
                mesh.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return mesh
    }

    /// Axis along Z, radius 0.5, height 1, with caps.
    public static func cylinder(segments: Int = 48) -> Mesh {
        var mesh = Mesh()
        for segment in 0...segments {
            let phi = 2 * Float.pi * Float(segment) / Float(segments)
            let normal = SIMD3(cos(phi), sin(phi), 0)
            mesh.vertices.append(MeshVertex(position: SIMD3(normal.x * 0.5, normal.y * 0.5, -0.5), normal: normal))
            mesh.vertices.append(MeshVertex(position: SIMD3(normal.x * 0.5, normal.y * 0.5, 0.5), normal: normal))
        }
        for segment in 0..<UInt32(segments) {
            let a = segment * 2
            mesh.indices += [a, a + 1, a + 2, a + 2, a + 1, a + 3]
        }
        for (z, sign) in [(Float(0.5), Float(1)), (Float(-0.5), Float(-1))] {
            let centre = UInt32(mesh.vertices.count)
            mesh.vertices.append(MeshVertex(position: [0, 0, z], normal: [0, 0, sign]))
            for segment in 0...segments {
                let phi = 2 * Float.pi * Float(segment) / Float(segments)
                mesh.vertices.append(MeshVertex(position: [0.5 * cos(phi), 0.5 * sin(phi), z], normal: [0, 0, sign]))
            }
            for segment in 0..<UInt32(segments) {
                mesh.indices += sign > 0
                    ? [centre, centre + 1 + segment, centre + 2 + segment]
                    : [centre, centre + 2 + segment, centre + 1 + segment]
            }
        }
        return mesh
    }

    public static func box() -> Mesh {
        var mesh = Mesh()
        let faces: [(normal: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>)] = [
            ([1, 0, 0], [0, 1, 0], [0, 0, 1]), ([-1, 0, 0], [0, 0, 1], [0, 1, 0]),
            ([0, 1, 0], [0, 0, 1], [1, 0, 0]), ([0, -1, 0], [1, 0, 0], [0, 0, 1]),
            ([0, 0, 1], [1, 0, 0], [0, 1, 0]), ([0, 0, -1], [0, 1, 0], [1, 0, 0]),
        ]
        for face in faces {
            let centre = face.normal * 0.5
            func vertex(_ s: Float, _ t: Float) -> MeshVertex {
                MeshVertex(position: centre + face.u * (0.5 * s) + face.v * (0.5 * t), normal: face.normal)
            }
            mesh.addQuad(vertex(-1, -1), vertex(1, -1), vertex(1, 1), vertex(-1, 1))
        }
        return mesh
    }
}

import Foundation
import ModelIO
import simd

public enum MeshError: Error, Equatable, Sendable {
    case unreadable(String)
    case noTriangles
}

/// Reads STL, OBJ, PLY and USD/USDZ through ModelIO into one triangle mesh, with every object's placement applied.
public enum MeshImport {
    public static let extensions = ["stl", "obj", "ply", "usd", "usda", "usdc", "usdz"]

    public static func load(_ url: URL) throws(MeshError) -> TriangleMesh {
        guard MDLAsset.canImportFileExtension(url.pathExtension.lowercased()) else { throw .unreadable(url.lastPathComponent) }
        let asset = MDLAsset(url: url)
        var vertices: [SIMD3<Float>] = []
        var triangles: [SIMD3<UInt32>] = []
        func visit(_ object: MDLObject) {
            if let mesh = object as? MDLMesh {
                append(mesh, transform: MDLTransform.globalTransform(with: object, atTime: 0), &vertices, &triangles)
            }
            for child in object.children.objects { visit(child) }
        }
        for index in 0..<asset.count { visit(asset.object(at: index)) }
        guard !triangles.isEmpty else { throw .noTriangles }
        return TriangleMesh(vertices: vertices, triangles: triangles)
    }

    private static func append(
        _ mesh: MDLMesh, transform: simd_float4x4, _ vertices: inout [SIMD3<Float>], _ triangles: inout [SIMD3<UInt32>]
    ) {
        guard let positions = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3) else { return }
        let base = UInt32(vertices.count)
        for k in 0..<mesh.vertexCount {
            let p = positions.dataStart.advanced(by: k * positions.stride).assumingMemoryBound(to: Float.self)
            let placed = transform * SIMD4(p[0], p[1], p[2], 1)
            vertices.append(SIMD3(placed.x, placed.y, placed.z))
        }
        for case let submesh as MDLSubmesh in mesh.submeshes ?? [] where submesh.geometryType == .triangles {
            let buffer = submesh.indexBuffer(asIndexType: .uInt32)
            let indices = buffer.map().bytes.assumingMemoryBound(to: UInt32.self)
            for t in stride(from: 0, to: submesh.indexCount - 2, by: 3) {
                triangles.append(SIMD3(indices[t], indices[t + 1], indices[t + 2]) &+ base)
            }
        }
    }
}

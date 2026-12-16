import AppKit
import CrucibleCAD
import CrucibleGeometry
import SceneKit
import simd

/// A solved part's von Mises stress drawn on its surface: each vertex of the part's mesh takes the colour of the stress at the node
/// of the solver's mesh nearest to it, on a ramp from blue at no stress to red at `limit` and over.
enum StressPlot {
    /// The ramp's colour for a stress that is `share` of the limit, from blue through cyan, green and yellow to red.
    static func color(share: Float) -> SIMD3<Float> {
        let stops: [SIMD3<Float>] = [[0, 0, 0.6], [0, 0.5, 1], [0, 0.85, 0.4], [1, 0.9, 0], [0.9, 0.1, 0]]
        let place = min(max(share, 0), 1) * Float(stops.count - 1)
        let low = min(Int(place), stops.count - 2)
        return stops[low] + (stops[low + 1] - stops[low]) * (place - Float(low))
    }

    /// The part as a scene to look at: its surface in the part's own millimetres, coloured, and a camera that sees all of it. `values` are
    /// the stress at each vertex of `mesh`, megapascals.
    @MainActor static func scene(mesh: TriangleMesh, values: [Float], limit: Float) -> (scene: SCNScene, camera: SCNNode) {
        let normals = Self.normals(of: mesh)
        let colors = values.map { SIMD4<Float>(color(share: $0 / limit), 1) }
        func source(_ data: [SIMD3<Float>], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(
                data: data.withUnsafeBytes { Data($0) }, semantic: semantic, vectorCount: data.count, usesFloatComponents: true, componentsPerVector: 3,
                bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
        }
        let colorSource = SCNGeometrySource(
            data: colors.withUnsafeBytes { Data($0) }, semantic: .color, vectorCount: colors.count, usesFloatComponents: true, componentsPerVector: 4,
            bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD4<Float>>.stride)
        let faces = SCNGeometryElement(indices: mesh.triangles.flatMap { [$0.x, $0.y, $0.z] }, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [source(mesh.vertices, .vertex), source(normals, .normal), colorSource], elements: [faces])
        let material = SCNMaterial()
        material.diffuse.contents = NSColor.white
        material.isDoubleSided = true
        geometry.materials = [material]
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        scene.background.contents = NSColor(white: 0.94, alpha: 1)

        // The camera looks at the middle of the part from a corner, as far as its size asks.
        let bounds = mesh.bounds
        let middle = SIMD3<Float>((bounds.min + bounds.max) / 2)
        let radius = Float(simd_length(bounds.size) / 2)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = Double(radius) / 100
        camera.camera?.zFar = Double(radius) * 20
        camera.position = SCNVector3(x: CGFloat(middle.x - radius * 1.2), y: CGFloat(middle.y - radius * 1.65), z: CGFloat(middle.z + radius * 1.05))
        camera.look(at: SCNVector3(x: CGFloat(middle.x), y: CGFloat(middle.y), z: CGFloat(middle.z)), up: SCNVector3(0, 0, 1), localFront: SCNVector3(0, 0, -1))
        scene.rootNode.addChildNode(camera)
        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .ambient
        light.light?.intensity = 500
        scene.rootNode.addChildNode(light)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 700
        sun.position = camera.position
        sun.look(at: SCNVector3(x: CGFloat(middle.x), y: CGFloat(middle.y), z: CGFloat(middle.z)))
        scene.rootNode.addChildNode(sun)
        return (scene, camera)
    }

    /// A smooth normal at each vertex: the faces round it, each by its area.
    static func normals(of mesh: TriangleMesh) -> [SIMD3<Float>] {
        var sums = [SIMD3<Float>](repeating: .zero, count: mesh.vertices.count)
        for face in mesh.triangles {
            let (a, b, c) = (mesh.vertices[Int(face.x)], mesh.vertices[Int(face.y)], mesh.vertices[Int(face.z)])
            let weighted = simd_cross(b - a, c - a)
            for corner in [face.x, face.y, face.z] { sums[Int(corner)] += weighted }
        }
        return sums.map { simd_length_squared($0) > 0 ? simd_normalize($0) : [0, 0, 1] }
    }
}

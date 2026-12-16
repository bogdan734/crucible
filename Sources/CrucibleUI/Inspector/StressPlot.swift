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
    @MainActor static func scene(mesh: TriangleMesh, values: [Float], limit: Float, aspect: Float = 1.2) -> (scene: SCNScene, camera: SCNNode) {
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

        // The camera looks from a corner, just far enough off for the part's box to fit the view's `aspect` (width over height)
        // with a margin, and moved sideways and up so that perspective leaves the box in the middle of the picture.
        let bounds = mesh.bounds
        let middle = SIMD3<Float>((bounds.min + bounds.max) / 2)
        let radius = Float(simd_length(bounds.size) / 2)
        let toward = simd_normalize(SIMD3<Float>(-1, -1.4, 1.1))
        let across = simd_normalize(simd_cross(-toward, [0, 0, 1]))
        let above = simd_cross(across, -toward)
        // Each corner as (to the right, up, towards the eye), from the middle of the box.
        let corners = (0..<8).map { index in
            let corner = SIMD3<Float>(
                Float(index & 1 == 0 ? bounds.min.x : bounds.max.x), Float(index & 2 == 0 ? bounds.min.y : bounds.max.y),
                Float(index & 4 == 0 ? bounds.min.z : bounds.max.z)) - middle
            return SIMD3<Float>(simd_dot(corner, across), simd_dot(corner, above), simd_dot(corner, toward))
        }
        // A narrow lens, as a CAD view's: a wide one would bend a flat plate out of shape.
        let lens: Float = .pi / 6
        let spread = SIMD2<Float>(aspect, 1) * (tan(lens / 2) * 0.9)
        /// The least and most sideways the eye may stand at `distance` for every corner to be in the picture, along one axis.
        func room(_ axis: Int, _ distance: Float) -> (least: Float, most: Float) {
            let least = corners.map { $0[axis] + $0.z * spread[axis] }.max()! - distance * spread[axis]
            let most = corners.map { $0[axis] - $0.z * spread[axis] }.min()! + distance * spread[axis]
            return (least, most)
        }
        let distance = (0..<2).map { axis in
            let at = room(axis, 0)
            return (at.least - at.most) / (2 * spread[axis])
        }.max()!
        let aside = (0..<2).map { axis in (room(axis, distance).least + room(axis, distance).most) / 2 }
        let looked = middle + across * aside[0] + above * aside[1]
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = CGFloat(lens * 180 / .pi)
        camera.camera?.projectionDirection = .vertical
        camera.camera?.zNear = Double(radius) / 100
        camera.camera?.zFar = Double(distance + radius) * 4
        let eye = looked + toward * distance
        camera.position = SCNVector3(x: CGFloat(eye.x), y: CGFloat(eye.y), z: CGFloat(eye.z))
        camera.look(at: SCNVector3(x: CGFloat(looked.x), y: CGFloat(looked.y), z: CGFloat(looked.z)), up: SCNVector3(0, 0, 1), localFront: SCNVector3(0, 0, -1))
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

    /// The mesh with its triangles split at the middles of their edges until none is longer than `maxEdge`: a flat face of an STL is a few
    /// wide triangles, and colours sampled at their corners alone would hide how the stress runs across it. Splits stop at 200 000
    /// vertices.
    static func refined(_ mesh: TriangleMesh, maxEdge: Float) -> TriangleMesh {
        var vertices = mesh.vertices
        var done: [SIMD3<UInt32>] = []
        var waiting = mesh.triangles
        var middles: [UInt64: UInt32] = [:]
        func middle(_ a: UInt32, _ b: UInt32) -> UInt32 {
            let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
            if let found = middles[key] { return found }
            vertices.append((vertices[Int(a)] + vertices[Int(b)]) / 2)
            middles[key] = UInt32(vertices.count - 1)
            return middles[key]!
        }
        while let face = waiting.popLast() {
            let (a, b, c) = (vertices[Int(face.x)], vertices[Int(face.y)], vertices[Int(face.z)])
            let longest = max(simd_distance(a, b), simd_distance(b, c), simd_distance(c, a))
            guard longest > maxEdge, vertices.count < 200_000 else {
                done.append(face)
                continue
            }
            let (ab, bc, ca) = (middle(face.x, face.y), middle(face.y, face.z), middle(face.z, face.x))
            waiting += [[face.x, ab, ca], [ab, face.y, bc], [ca, bc, face.z], [ab, bc, ca]]
        }
        return TriangleMesh(vertices: vertices, triangles: done)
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

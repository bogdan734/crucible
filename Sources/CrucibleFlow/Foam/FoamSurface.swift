import Foundation
import simd

/// Closed surfaces as ASCII STL for OpenFOAM's mesher, m.
public enum FoamSurface {
    /// A sphere of `radius` about `centre`: an icosahedron whose triangles are split in four `subdivisions` times, every point pushed
    /// out onto the sphere.
    public static func sphere(radius: Double, centre: SIMD3<Double> = .zero, subdivisions: Int) -> String {
        let t = (1 + 5.0.squareRoot()) / 2
        var points: [SIMD3<Double>] = [
            [-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0], [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t], [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1],
        ].map(simd_normalize)
        var faces: [SIMD3<Int>] = [
            [0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
            [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
        ]
        for _ in 0..<subdivisions {
            var middles: [SIMD2<Int>: Int] = [:]
            func middle(_ a: Int, _ b: Int) -> Int {
                let key = SIMD2(min(a, b), max(a, b))
                if let found = middles[key] { return found }
                points.append(simd_normalize(points[a] + points[b]))
                middles[key] = points.count - 1
                return points.count - 1
            }
            faces = faces.flatMap { face -> [SIMD3<Int>] in
                let (ab, bc, ca) = (middle(face.x, face.y), middle(face.y, face.z), middle(face.z, face.x))
                return [[face.x, ab, ca], [face.y, bc, ab], [face.z, ca, bc], [ab, bc, ca]]
            }
        }
        var text = "solid body\n"
        for face in faces {
            let (a, b, c) = (points[face.x], points[face.y], points[face.z])
            let normal = simd_normalize(simd_cross(b - a, c - a))
            text += "facet normal \(normal.x) \(normal.y) \(normal.z)\n outer loop\n"
            for p in [a, b, c] {
                let q = centre + p * radius
                text += "  vertex \(q.x) \(q.y) \(q.z)\n"
            }
            text += " endloop\nendfacet\n"
        }
        return text + "endsolid body\n"
    }
}

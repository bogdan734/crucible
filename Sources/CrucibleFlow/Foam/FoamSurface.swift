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

    /// An STL file, binary or ASCII, as ASCII STL with every point multiplied by `scale`: FreeCAD writes millimetres, OpenFOAM's
    /// cases are in metres.
    public static func scaled(_ data: Data, by scale: Double) throws -> String {
        let bytes = [UInt8](data)
        var triangles: [[SIMD3<Double>]] = []
        let count = bytes.count >= 84 ? Int(UInt32(bytes[80]) | UInt32(bytes[81]) << 8 | UInt32(bytes[82]) << 16 | UInt32(bytes[83]) << 24) : -1
        if count >= 0 && bytes.count == 84 + 50 * count {
            func float(_ at: Int) -> Double {
                Double(Float(bitPattern: UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24))
            }
            for index in 0..<count {
                let base = 84 + 50 * index + 12
                triangles.append((0..<3).map { corner in SIMD3(float(base + 12 * corner), float(base + 12 * corner + 4), float(base + 12 * corner + 8)) })
            }
        } else {
            guard let text = String(data: data, encoding: .utf8) else { throw FoamEngine.Failure("the surface is neither binary nor ASCII STL") }
            var corners: [SIMD3<Double>] = []
            for line in text.split(separator: "\n") {
                let words = line.split(whereSeparator: \.isWhitespace)
                guard words.first == "vertex", words.count == 4, let x = Double(words[1]), let y = Double(words[2]), let z = Double(words[3]) else { continue }
                corners.append(SIMD3(x, y, z))
                if corners.count == 3 {
                    triangles.append(corners)
                    corners = []
                }
            }
        }
        guard !triangles.isEmpty else { throw FoamEngine.Failure("the surface has no triangles") }
        var text = "solid body\n"
        for corners in triangles {
            let (a, b, c) = (corners[0] * scale, corners[1] * scale, corners[2] * scale)
            let cross = simd_cross(b - a, c - a), length = simd_length(cross)
            let normal = length > 0 ? cross / length : SIMD3<Double>(0, 0, 1)
            text += "facet normal \(normal.x) \(normal.y) \(normal.z)\n outer loop\n"
            for p in [a, b, c] { text += "  vertex \(p.x) \(p.y) \(p.z)\n" }
            text += " endloop\nendfacet\n"
        }
        return text + "endsolid body\n"
    }
}

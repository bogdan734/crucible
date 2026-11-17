import CrucibleGPU
import Foundation
import simd

/// The surface of a scene's bodies as triangles, for solvers that want one (OpenFOAM's snappyHexMesh). Their distance field is
/// sampled on a lattice round them and meshed by surface nets: a vertex in each lattice cell the surface crosses, at the mean of
/// where it crosses that cell's edges, then moved onto the surface along the field's gradient; two triangles across each lattice
/// edge the surface crosses, turned to face out of the solid.
public struct BodySurface: Sendable {
    /// Metres; each triangle counterclockwise seen from outside.
    public let mesh: TriangleMesh
    /// m²: the bodies' shadow along x.
    public let frontalArea: Double

    /// `cells` lattice cells along the bodies' longest side.
    public static func make(program: ShapeProgram, context: GPUContext, cells: Int) throws -> BodySurface {
        let sampler = try ShapeSampler(context: context, program: program)
        let box = program.bounds, step = box.size.max() / Double(cells)
        // Two cells of air on every side, so that no crossing edge lies on the lattice's border.
        let origin = box.min - 2 * step
        let count = SIMD3<Int>(((box.size + 4 * step) / step).rounded(.up)) &+ 1
        let plane = count.x * count.y
        func position(_ p: SIMD3<Int>) -> SIMD3<Double> { origin + step * SIMD3<Double>(p) }
        var field: [Float] = []
        field.reserveCapacity(plane * count.z)
        for k in 0..<count.z {
            var points: [SIMD3<Float>] = []
            points.reserveCapacity(plane)
            for j in 0..<count.y { for i in 0..<count.x { points.append(SIMD3<Float>(position([i, j, k]))) } }
            field += sampler.distances(points)
        }
        func index(_ p: SIMD3<Int>) -> Int { p.x + count.x * (p.y + count.y * p.z) }
        let corners: [SIMD3<Int>] = [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 1, 0], [0, 0, 1], [1, 0, 1], [0, 1, 1], [1, 1, 1]]
        let edges = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        var vertexOf = [Int32](repeating: -1, count: field.count), vertices: [SIMD3<Double>] = []
        for k in 0..<(count.z - 1) {
            for j in 0..<(count.y - 1) {
                for i in 0..<(count.x - 1) {
                    let cell = SIMD3(i, j, k), d = corners.map { field[index(cell &+ $0)] }
                    let inside = d.map { $0 < 0 }
                    guard inside.contains(true), inside.contains(false) else { continue }
                    var sum = SIMD3<Double>.zero, crossings = 0.0
                    for (a, b) in edges where inside[a] != inside[b] {
                        sum += SIMD3<Double>(corners[a]) + Double(d[a] / (d[a] - d[b])) * SIMD3<Double>(corners[b] &- corners[a])
                        crossings += 1
                    }
                    vertexOf[index(cell)] = Int32(vertices.count)
                    vertices.append(position(cell) + step * sum / crossings)
                }
            }
        }
        // Onto the surface, twice: back along the gradient by the distance, the gradient by central differences a quarter cell wide.
        let nudge = step / 4
        let offsets: [SIMD3<Double>] = [.zero, [nudge, 0, 0], [-nudge, 0, 0], [0, nudge, 0], [0, -nudge, 0], [0, 0, nudge], [0, 0, -nudge]]
        for _ in 0..<2 {
            let sampled = sampler.distances(vertices.flatMap { v in offsets.map { SIMD3<Float>(v + $0) } }).map(Double.init)
            for v in vertices.indices {
                let d = Array(sampled[(7 * v)..<(7 * v + 7)])
                let gradient = SIMD3(d[1] - d[2], d[3] - d[4], d[5] - d[6]) / (2 * nudge), length = simd_length_squared(gradient)
                if length > 0 { vertices[v] -= d[0] * gradient / length }
            }
        }
        var triangles: [SIMD3<UInt32>] = []
        let units: [SIMD3<Int>] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for axis in 0..<3 {
            // Round the edge seen from its far end, the four cells sharing it counterclockwise.
            let (along, b, c) = (units[axis], units[(axis + 1) % 3], units[(axis + 2) % 3])
            for k in 1..<(count.z - 1) {
                for j in 1..<(count.y - 1) {
                    for i in 1..<(count.x - 1) {
                        let p = SIMD3(i, j, k)
                        let (here, there) = (field[index(p)], field[index(p &+ along)])
                        guard (here < 0) != (there < 0) else { continue }
                        let ring = [p &- b &- c, p &- c, p, p &- b].map { UInt32(vertexOf[index($0)]) }
                        let quad = here < 0 ? ring : ring.reversed()
                        triangles += [SIMD3(quad[0], quad[1], quad[2]), SIMD3(quad[0], quad[2], quad[3])]
                    }
                }
            }
        }
        return BodySurface(
            mesh: TriangleMesh(vertices: vertices.map { SIMD3<Float>($0) }, triangles: triangles), frontalArea: shadow(of: program, sampler: sampler))
    }

    /// m²: rays along x through a lattice of 512 across the bodies' wider side, each standing for its share of the y–z plane;
    /// a ray that meets any body is in the shadow.
    private static func shadow(of program: ShapeProgram, sampler: ShapeSampler) -> Double {
        let box = program.bounds, spacing = Swift.max(box.size.y, box.size.z) / 512
        let (across, up) = (Int((box.size.y / spacing).rounded(.up)), Int((box.size.z / spacing).rounded(.up)))
        var rays: [ShapeSampler.Ray] = []
        for k in 0..<up {
            for j in 0..<across {
                let origin = SIMD3(box.min.x - spacing, box.min.y + (Double(j) + 0.5) * spacing, box.min.z + (Double(k) + 0.5) * spacing)
                rays.append(ShapeSampler.Ray(origin: SIMD3<Float>(origin), direction: [1, 0, 0], limit: Float(box.size.x + 2 * spacing)))
            }
        }
        var hit = [Bool](repeating: false, count: rays.count)
        for body in program.bodies {
            guard let node = program.nodes.firstIndex(of: body.id) else { continue }
            for (ray, distance) in sampler.trace(node: node, rays).enumerated() where distance != nil { hit[ray] = true }
        }
        return Double(hit.filter { $0 }.count) * spacing * spacing
    }
}

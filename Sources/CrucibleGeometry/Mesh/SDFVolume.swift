import Foundation
import simd

/// Signed distances of a closed mesh on a grid around it, negative inside. Exact within `band` cells of the surface;
/// further out it is the distance to the closest surface point carried over from the neighbouring cells: never less than
/// the true one, the same over a flat face, and otherwise close to it. Shadows and ambient occlusion sample well past the
/// band, so a value held there would darken flat faces. Inside and outside come from counting where rays along x cross the
/// surface, so the mesh should be closed (see `MeshReport`).
public struct SDFVolume: Sendable, Equatable {
    /// Centre of cell (0, 0, 0), metres.
    public let origin: SIMD3<Float>
    public let cell: Float
    public let size: SIMD3<Int32>
    public let values: [Float]

    /// `cells` across the longest side of the mesh, plus a margin of `band` + 1 cells all round.
    public static func build(_ mesh: TriangleMesh, cells: Int, band: Int = 3) -> SDFVolume {
        let box = mesh.bounds
        let extent = SIMD3<Float>(box.size)
        let cell = Swift.max(extent.max() / Float(cells), 1e-6)
        let pad = Float(band + 1)
        let origin = SIMD3<Float>(box.min) - pad * cell
        let size = SIMD3<Int32>((extent / cell).rounded(.up)) &+ Int32(2 * (band + 1) + 1)
        let (nx, ny, nz) = (Int(size.x), Int(size.y), Int(size.z))
        let far = Float(band) * cell
        var values = [Float](repeating: .infinity, count: nx * ny * nz)
        // The surface point each cell's distance is measured to.
        var nearest = [SIMD3<Float>](repeating: .zero, count: nx * ny * nz)
        func centre(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> { origin + SIMD3<Float>(Float(x), Float(y), Float(z)) * cell }

        let corners = mesh.triangles.map { (mesh.vertices[Int($0.x)], mesh.vertices[Int($0.y)], mesh.vertices[Int($0.z)]) }
        func index(_ p: SIMD3<Float>) -> SIMD3<Int> { SIMD3<Int>(((p - origin) / cell).rounded(.down)) }
        for (a, b, c) in corners {
            let low = simd_max(index(simd_min(a, simd_min(b, c)) - far), .zero)
            let high = simd_min(index(simd_max(a, simd_max(b, c)) + far) &+ 1, SIMD3(nx - 1, ny - 1, nz - 1))
            guard all(low .<= high) else { continue }
            for z in low.z...high.z {
                for y in low.y...high.y {
                    for x in low.x...high.x {
                        let p = centre(x, y, z)
                        let k = x + nx * (y + ny * z)
                        let point = closestPoint(p, a, b, c)
                        let distance = simd_distance(p, point)
                        if distance < values[k] { (values[k], nearest[k]) = (distance, point) }
                    }
                }
            }
        }
        carryOn(&values, &nearest, size: (nx, ny, nz), centre: centre)

        // Rows along x, nudged off the grid so they never pass exactly through an edge.
        var rows = [[Float]](repeating: [], count: ny * nz)
        let nudge = SIMD2<Float>(0.000_617, 0.000_379) * cell
        for (a, b, c) in corners {
            let low = SIMD2(Swift.min(a.y, b.y, c.y), Swift.min(a.z, b.z, c.z))
            let high = SIMD2(Swift.max(a.y, b.y, c.y), Swift.max(a.z, b.z, c.z))
            let first = simd_max(SIMD2<Int>(((low - SIMD2(origin.y, origin.z) - nudge) / cell).rounded(.up)), .zero)
            let last = simd_min(SIMD2<Int>(((high - SIMD2(origin.y, origin.z) - nudge) / cell).rounded(.down)), SIMD2(ny - 1, nz - 1))
            guard all(first .<= last) else { continue }
            for z in first.y...last.y {
                for y in first.x...last.x {
                    let point = SIMD2(origin.y, origin.z) + SIMD2(Float(y), Float(z)) * cell + nudge
                    if let x = crossing(point, a, b, c) { rows[y + ny * z].append(x) }
                }
            }
        }
        for z in 0..<nz {
            for y in 0..<ny {
                let crossings = rows[y + ny * z].sorted()
                for pair in stride(from: 0, to: crossings.count - 1, by: 2) {
                    let from = Swift.max(Int(((crossings[pair] - origin.x) / cell).rounded(.up)), 0)
                    let to = Swift.min(Int(((crossings[pair + 1] - origin.x) / cell).rounded(.down)), nx - 1)
                    guard from <= to else { continue }
                    for x in from...to { values[x + nx * (y + ny * z)] = -values[x + nx * (y + ny * z)] }
                }
            }
        }
        return SDFVolume(origin: origin, cell: cell, size: size, values: values)
    }

    /// Sweeps each line of the grid both ways, along x, then y, then z, twice over: a cell takes its neighbour's surface point
    /// when that is nearer than its own.
    private static func carryOn(
        _ values: inout [Float], _ nearest: inout [SIMD3<Float>], size: (Int, Int, Int), centre: (Int, Int, Int) -> SIMD3<Float>
    ) {
        let (nx, ny, nz) = size
        for _ in 0..<2 {
            for axis in 0..<3 {
                let (length, stride) = [(nx, 1), (ny, nx), (nz, nx * ny)][axis]
                for backwards in [false, true] {
                    for step in 1..<length {
                        let i = backwards ? length - 1 - step : step
                        let across = axis == 0 ? (ny, nz) : axis == 1 ? (nx, nz) : (nx, ny)
                        for v in 0..<across.1 {
                            for u in 0..<across.0 {
                                let (x, y, z) = axis == 0 ? (i, u, v) : axis == 1 ? (u, i, v) : (u, v, i)
                                let k = x + nx * (y + ny * z)
                                let from = k + (backwards ? stride : -stride)
                                guard values[from].isFinite else { continue }
                                let distance = simd_distance(centre(x, y, z), nearest[from])
                                if distance < values[k] { (values[k], nearest[k]) = (distance, nearest[from]) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The volume's numbers as a shape block reads them: size, cell, origin, then the values.
    var packed: [Float] {
        [Float(size.x), Float(size.y), Float(size.z), cell, origin.x, origin.y, origin.z] + values
    }

    var bounds: AABB {
        AABB(min: SIMD3<Double>(origin), max: SIMD3<Double>(origin + SIMD3<Float>(size &- 1) * cell))
    }

    /// The x where the line through (·, point.y, point.z) along x meets the triangle, if it does.
    private static func crossing(_ point: SIMD2<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float? {
        let (pa, pb, pc) = (SIMD2(a.y, a.z), SIMD2(b.y, b.z), SIMD2(c.y, c.z))
        func cross(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float { u.x * v.y - u.y * v.x }
        let area = cross(pb - pa, pc - pa)
        guard abs(area) > 1e-20 else { return nil }
        let wa = cross(pb - point, pc - point) / area
        let wb = cross(pc - point, pa - point) / area
        let wc = 1 - wa - wb
        guard wa >= 0, wb >= 0, wc >= 0 else { return nil }
        return wa * a.x + wb * b.x + wc * c.x
    }

    /// Closest point of triangle abc to p (Ericson, Real-Time Collision Detection, 5.1.5).
    private static func closestPoint(_ p: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> SIMD3<Float> {
        let ab = b - a
        let ac = c - a
        let ap = p - a
        let d1 = simd_dot(ab, ap)
        let d2 = simd_dot(ac, ap)
        if d1 <= 0, d2 <= 0 { return a }
        let bp = p - b
        let d3 = simd_dot(ab, bp)
        let d4 = simd_dot(ac, bp)
        if d3 >= 0, d4 <= d3 { return b }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0, d1 >= 0, d3 <= 0 { return a + d1 / (d1 - d3) * ab }
        let cp = p - c
        let d5 = simd_dot(ab, cp)
        let d6 = simd_dot(ac, cp)
        if d6 >= 0, d5 <= d6 { return c }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0, d2 >= 0, d6 <= 0 { return a + d2 / (d2 - d6) * ac }
        let va = d3 * d6 - d5 * d4
        if va <= 0, d4 - d3 >= 0, d5 - d6 >= 0 { return b + (d4 - d3) / ((d4 - d3) + (d5 - d6)) * (c - b) }
        let denominator = 1 / (va + vb + vc)
        return a + ab * (vb * denominator) + ac * (vc * denominator)
    }
}

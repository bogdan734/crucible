import CrucibleFlow
import simd

/// Lines that follow the flow, traced through the velocity of a snapshot in its own cell coordinates.
enum Streamlines {
    /// Midpoint steps of half a cell; a line stops outside the grid, inside a wall or where the flow stalls.
    static func trace(_ field: FieldSnapshot, from seeds: [SIMD3<Float>], maxSteps: Int = 4000) -> [[SIMD3<Float>]] {
        seeds.map { seed in
            var line = [seed]
            var p = seed
            for _ in 0..<maxSteps {
                guard let u1 = velocity(field, at: p), simd_length(u1) > 1e-6 else { break }
                let mid = p + 0.25 * simd_normalize(u1)
                guard let u2 = velocity(field, at: mid), simd_length(u2) > 1e-6 else { break }
                p += 0.5 * simd_normalize(u2)
                line.append(p)
            }
            return line
        }
    }

    /// Trilinear velocity, or nil outside the grid or next to a solid cell.
    static func velocity(_ field: FieldSnapshot, at p: SIMD3<Float>) -> SIMD3<Float>? {
        let g = field.grid
        let upper = SIMD3<Float>(Float(g.nx - 1), Float(g.ny - 1), Float(g.nz - 1))
        let q = simd_clamp(p, .zero, upper)
        guard q == p else { return nil }
        let base = SIMD3<Int>(Int(min(q.x, upper.x - 1)), Int(min(q.y, max(upper.y - 1, 0))), Int(min(q.z, max(upper.z - 1, 0))))
        let f = q - SIMD3<Float>(base)
        var sum = SIMD3<Float>.zero
        for corner in 0..<8 {
            let o = SIMD3<Int>(corner & 1, (corner >> 1) & 1, (corner >> 2) & 1)
            let c = simd_min(base &+ o, SIMD3(g.nx - 1, g.ny - 1, g.nz - 1))
            let k = field.index(c.x, c.y, c.z)
            guard field.rho[k] > 0 else { return nil }
            let weight = (o.x == 1 ? f.x : 1 - f.x) * (o.y == 1 ? f.y : 1 - f.y) * (o.z == 1 ? f.z : 1 - f.z)
            sum += weight * field.u[k]
        }
        return sum
    }
}

import simd

/// A plain double-precision LBM on small periodic grids: the yardstick for the GPU kernel.
/// Each step streams (pull, half-way bounce-back at solid cells) and then collides with Guo forcing.
public struct ReferenceLBM {
    public let nx: Int
    public let ny: Int
    public let nz: Int
    public let tau: Double
    public let collision: Collision
    public let force: SIMD3<Double>
    public let solid: [Bool]

    /// Post-collision populations, `cell * 19 + direction`.
    private var post: [Double]

    /// Starts from equilibrium of `initial(cell)` = (density, velocity), taken as the post-collision state of step -1.
    public init(
        nx: Int, ny: Int, nz: Int, tau: Double, collision: Collision = .srt, force: SIMD3<Double> = .zero,
        solid: [Bool]? = nil, initial: (SIMD3<Int>) -> (Double, SIMD3<Double>) = { _ in (1, .zero) }
    ) {
        self.nx = nx
        self.ny = ny
        self.nz = nz
        self.tau = tau
        self.collision = collision
        self.force = force
        self.solid = solid ?? Array(repeating: false, count: nx * ny * nz)
        post = []
        post.reserveCapacity(nx * ny * nz * 19)
        for z in 0..<nz {
            for y in 0..<ny {
                for x in 0..<nx {
                    let (rho, u) = initial([x, y, z])
                    post += D3Q19.equilibrium(rho: rho, u: u)
                }
            }
        }
    }

    public func index(_ p: SIMD3<Int>) -> Int { p.x + nx * (p.y + ny * p.z) }

    public mutating func step() {
        var next = post
        for z in 0..<nz {
            for y in 0..<ny {
                for x in 0..<nx {
                    let cell = index([x, y, z])
                    guard !solid[cell] else { continue }
                    let collided = collide(streamed(into: [x, y, z]))
                    for i in 0..<19 { next[cell * 19 + i] = collided[i] }
                }
            }
        }
        post = next
    }

    /// Density of the populations that arrive at `p` in the next step.
    public func density(_ p: SIMD3<Int>) -> Double { streamed(into: p).reduce(0, +) }

    /// Velocity with the half-force correction, as the collision sees it.
    public func velocity(_ p: SIMD3<Int>) -> SIMD3<Double> {
        let f = streamed(into: p)
        return Self.momentum(f, force: force) / f.reduce(0, +)
    }

    /// Momentum the fluid hands to all solid cells in one step: twice the populations that hit a wall.
    public func wallForce() -> SIMD3<Double> {
        var total = SIMD3<Double>.zero
        for z in 0..<nz {
            for y in 0..<ny {
                for x in 0..<nx where !solid[index([x, y, z])] {
                    let cell = index([x, y, z])
                    for i in 1..<19 where solid[index(wrap([x, y, z] &+ SIMD3<Int>(truncatingIfNeeded: D3Q19.c[i])))] {
                        total += 2 * post[cell * 19 + i] * SIMD3<Double>(D3Q19.c[i])
                    }
                }
            }
        }
        return total
    }

    private func wrap(_ p: SIMD3<Int>) -> SIMD3<Int> {
        [(p.x + nx) % nx, (p.y + ny) % ny, (p.z + nz) % nz]
    }

    private func streamed(into p: SIMD3<Int>) -> [Double] {
        let cell = index(p)
        return (0..<19).map { i in
            let from = index(wrap(p &- SIMD3<Int>(truncatingIfNeeded: D3Q19.c[i])))
            return solid[from] ? post[cell * 19 + D3Q19.opposite[i]] : post[from * 19 + i]
        }
    }

    private static func momentum(_ f: [Double], force: SIMD3<Double>) -> SIMD3<Double> {
        var j = SIMD3<Double>.zero
        for i in 0..<19 { j += f[i] * SIMD3<Double>(D3Q19.c[i]) }
        return j + 0.5 * force
    }

    private func collide(_ f: [Double]) -> [Double] {
        let rho = f.reduce(0, +)
        let u = Self.momentum(f, force: force) / rho
        let eq = D3Q19.equilibrium(rho: rho, u: u)
        let source: [Double] = (0..<19).map { i in
            let c = SIMD3<Double>(D3Q19.c[i])
            return Double(D3Q19.w[i]) * (3 * (c - u) + 9 * (c * u).sum() * c).dot(force)
        }
        let omega = 1 / tau
        switch collision {
        case .srt:
            return (0..<19).map { f[$0] - omega * (f[$0] - eq[$0]) + (1 - omega / 2) * source[$0] }
        case .trt:
            let omegaMinus = 1 / (0.5 + 0.1875 / (tau - 0.5))
            var out = f
            out[0] = f[0] - omega * (f[0] - eq[0]) + (1 - omega / 2) * source[0]
            for i in stride(from: 1, to: 19, by: 2) {
                let o = i + 1
                let plus = 0.5 * (f[i] + f[o]) - 0.5 * (eq[i] + eq[o])
                let minus = 0.5 * (f[i] - f[o]) - 0.5 * (eq[i] - eq[o])
                let sPlus = 0.5 * (source[i] + source[o])
                let sMinus = 0.5 * (source[i] - source[o])
                out[i] = f[i] - omega * plus - omegaMinus * minus + (1 - omega / 2) * sPlus + (1 - omegaMinus / 2) * sMinus
                out[o] = f[o] - omega * plus + omegaMinus * minus + (1 - omega / 2) * sPlus - (1 - omegaMinus / 2) * sMinus
            }
            return out
        case .regularized:
            // Projects f - eq + source / 2, which carries no mass and no momentum, on the second-order Hermite part.
            var pi = simd_double3x3()
            for i in 0..<19 {
                let c = SIMD3<Double>(D3Q19.c[i])
                pi += (f[i] - eq[i] + source[i] / 2) * simd_double3x3(rows: [c * c.x, c * c.y, c * c.z])
            }
            let trace = (pi[0, 0] + pi[1, 1] + pi[2, 2]) / 3
            return (0..<19).map { i in
                let c = SIMD3<Double>(D3Q19.c[i])
                let qpi = (pi * c).dot(c) - trace
                return eq[i] + (1 - omega) * 4.5 * D3Q19.w[i] * qpi + source[i] / 2
            }
        }
    }
}

extension SIMD3 where Scalar == Double {
    fileprivate func dot(_ other: SIMD3<Double>) -> Double { (self * other).sum() }
}

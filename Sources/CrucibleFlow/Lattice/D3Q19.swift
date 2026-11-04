/// The D3Q19 velocity set. Directions come in pairs: odd `i` and `i + 1` point opposite ways.
public enum D3Q19 {
    public static let count = 19

    public static let c: [SIMD3<Int32>] = [
        [0, 0, 0],
        [1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1],
        [1, 1, 0], [-1, -1, 0], [1, 0, 1], [-1, 0, -1], [0, 1, 1], [0, -1, -1],
        [1, -1, 0], [-1, 1, 0], [1, 0, -1], [-1, 0, 1], [0, 1, -1], [0, -1, 1],
    ]

    /// Exact in double precision so that mass sums to machine precision on the CPU; the GPU source has its own floats.
    public static let w: [Double] = [1.0 / 3.0] + Array(repeating: 1.0 / 18.0, count: 6) + Array(repeating: 1.0 / 36.0, count: 12)

    public static let opposite: [Int] = (0..<19).map { $0 == 0 ? 0 : ($0 % 2 == 1 ? $0 + 1 : $0 - 1) }

    /// Second-order equilibrium with c_s² = 1/3.
    public static func equilibrium(rho: Double, u: SIMD3<Double>) -> [Double] {
        let uu = 1.5 * (u * u).sum()
        return (0..<count).map { i in
            let cu = 3 * (SIMD3<Double>(c[i]) * u).sum()
            return Double(w[i]) * rho * (1 + cu + 0.5 * cu * cu - uu)
        }
    }
}

/// Converts between physical units and lattice units (dx = dt = 1, density 1).
public struct LatticeUnits: Equatable, Sendable {
    /// Cell size in metres.
    public let dx: Double
    /// Time step in seconds.
    public let dt: Double
    /// Flow speed in lattice units; keeps the Mach number low when well below 0.1.
    public let uLattice: Double
    public let nuLattice: Double

    public init(dx: Double, uLattice: Double, uPhys: Double, nuPhys: Double) {
        self.dx = dx
        self.uLattice = uLattice
        dt = uLattice * dx / uPhys
        nuLattice = nuPhys * dt / (dx * dx)
    }

    /// BGK relaxation time; values at 0.5 are only stable with a turbulence model.
    public var tau: Double { 3 * nuLattice + 0.5 }

    public func reynolds(length: Double) -> Double { uLattice * (length / dx) / nuLattice }

    /// A lattice force (density 1) in newtons for a fluid of the given density.
    public func newtons(_ latticeForce: Double, density: Double) -> Double {
        latticeForce * density * dx * dx * dx * dx / (dt * dt)
    }
}

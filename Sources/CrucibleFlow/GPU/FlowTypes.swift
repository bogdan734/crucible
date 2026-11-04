/// `regularized` relaxes only the second-order part of the non-equilibrium (Latt and Chopard 2006): what is left of
/// the other modes is dropped every step, so the grid-scale density checkerboard of SRT near tau = 1/2 dies out.
public enum Collision: Sendable { case srt, trt, regularized }

public struct GridSize: Hashable, Sendable {
    public let nx: Int
    public let ny: Int
    public let nz: Int

    public init(nx: Int, ny: Int, nz: Int) {
        self.nx = nx
        self.ny = ny
        self.nz = nz
    }

    public var cells: Int { nx * ny * nz }
}

/// How populations are kept in GPU memory. FP16S stores `f - w` in half precision scaled by 2^15 (Lehmann et al. 2022).
public enum Storage: Sendable {
    case fp16s, fp32

    var bytesPerPopulation: Int { self == .fp16s ? 2 : 4 }
}

public enum CellType: UInt8, Sendable {
    case fluid = 0
    /// Bounce-back wall; a body with a motion makes it a moving wall.
    case solid = 1
    /// Equilibrium at density 1 and the inflow velocity.
    case inflow = 2
    /// Equilibrium at density 1 and the velocity of the cell upstream in x one step earlier.
    case outflow = 3
}

/// Motion of a body in lattice units; the centre also serves as the pivot for torque.
public struct BodyMotion: Equatable, Sendable {
    public var velocity: SIMD3<Double>
    public var angularVelocity: SIMD3<Double>
    public var center: SIMD3<Double>

    public init(velocity: SIMD3<Double> = .zero, angularVelocity: SIMD3<Double> = .zero, center: SIMD3<Double> = .zero) {
        self.velocity = velocity
        self.angularVelocity = angularVelocity
        self.center = center
    }
}

public struct FlowSettings: Sendable {
    public enum Inflow: Equatable, Sendable {
        case uniform(SIMD3<Double>)
        /// Poiseuille profile in x between walls on the first and last y rows.
        case parabolicX(peak: Double)
    }

    public var tau: Double
    public var collision: Collision
    /// Smagorinsky constant; nil switches the turbulence model off.
    public var smagorinsky: Double?
    /// Body force per cell, lattice units.
    public var force: SIMD3<Double>
    public var inflow: Inflow
    /// Cells next to the inlet and outlet planes with raised viscosity, to damp waves; 0 switches it off.
    public var sponge: Int
    /// Walls slide so that the cell next to them carries the stress of Spalding's law of the wall: for boundary
    /// layers far thinner than a cell. Off, walls do not slip.
    public var wallModel: Bool

    public init(
        tau: Double, collision: Collision = .trt, smagorinsky: Double? = nil, force: SIMD3<Double> = .zero,
        inflow: Inflow = .uniform(.zero), sponge: Int = 0, wallModel: Bool = false
    ) {
        self.tau = tau
        self.collision = collision
        self.smagorinsky = smagorinsky
        self.force = force
        self.inflow = inflow
        self.sponge = sponge
        self.wallModel = wallModel
    }
}

/// Density and velocity on every `stride`-th cell; solid cells have density 0.
public struct FieldSnapshot: Sendable {
    public let grid: GridSize
    public let stride: Int
    public let rho: [Float]
    public let u: [SIMD3<Float>]

    public func index(_ x: Int, _ y: Int, _ z: Int) -> Int { x + grid.nx * (y + grid.ny * z) }
}

/// A fluid cell next to a wall: the direction into the wall, the wall's body and the fraction of the link at which
/// the wall cuts it (½ is the classic halfway wall). Same layout as `WallLink` in the kernels.
public struct WallLink: Equatable, Sendable {
    public var cell: UInt32
    public var direction: UInt8
    public var body: UInt8
    public var q: Float16

    public init(cell: UInt32, direction: UInt8, body: UInt8, q: Float16) {
        self.cell = cell
        self.direction = direction
        self.body = body
        self.q = q
    }
}

/// Force and torque in lattice units.
public struct Force: Equatable, Sendable {
    public var force: SIMD3<Double>
    public var torque: SIMD3<Double>
}

public enum LBMError: Error, Equatable, Sendable {
    case tooManyBodies(UInt8)
    case gpu(String)
}

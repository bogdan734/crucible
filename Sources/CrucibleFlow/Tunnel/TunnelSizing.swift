import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import simd

/// The air around the body: domain size, cell size and lattice units for one fidelity.
public struct TunnelSetup: Sendable {
    public let grid: GridSize
    public let units: LatticeUnits
    /// Position in metres of the centre of cell (0, 0, 0).
    public let origin: SIMD3<Double>
    /// With a floor, its surface is at z = 0: the first row of cells lies below it, centred half a cell down.
    public let road: RoadMode

    public var layout: TunnelLayout { TunnelLayout(origin: origin, dx: units.dx, road: road) }

    public func cell(_ position: SIMD3<Double>) -> SIMD3<Double> { (position - origin) / units.dx }
    public func position(_ cell: SIMD3<Int>) -> SIMD3<Double> { origin + SIMD3<Double>(cell) * units.dx }
}

public enum TunnelSizing {
    /// Cells the domain gets per fidelity; with the domain rules below a 4.5 m car gets about 5, 2.7, 1.8 and 1.3 cm cells.
    public static let defaultCells: [Fidelity: Int] = [
        .look: 4_000_000, .work: 30_000_000, .fine: 100_000_000, .reference: 250_000_000,
    ]

    /// Free-stream blockage of the body's bounding box stays at or below this.
    public static let maxBlockage = 0.05

    /// Upstream at least 0.7 body lengths and 3 cross sizes, downstream 1.4 lengths and 6 cross sizes.
    /// With a floor the domain starts at the floor and reaches 1.5 body heights above the body.
    /// Lattice speed follows the physical Mach number, kept between 0.02 and 0.08.
    public static func setup(
        body: AABB, speed: Double, kinematicViscosity: Double, soundSpeed: Double, cells: Int, budget: GPUBudget,
        road: RoadMode, storage: Storage = .fp16s
    ) throws -> TunnelSetup {
        let size = body.size
        let cross = Swift.max(size.y, size.z)
        let upstream = Swift.max(0.7 * size.x, 3 * cross)
        let downstream = Swift.max(1.4 * size.x, 6 * cross)
        let widen = (1 / maxBlockage).squareRoot()
        let ground = road != .none
        let length = upstream + size.x + downstream
        let width = widen * size.y
        let height = ground ? Swift.max(widen * size.z, body.max.z + 1.5 * size.z) : widen * size.z
        let dx = cbrt(length * width * height / Double(cells))
        let grid = GridSize(
            nx: Int((length / dx).rounded(.up)), ny: Int((width / dx).rounded(.up)), nz: Int((height / dx).rounded(.up)))
        let needed = grid.cells * LBMSolver.bytesPerCell(storage)
        guard needed <= budget.capBytes - budget.reserved else {
            throw BudgetError.exceedsCap(requested: needed, available: budget.capBytes - budget.reserved)
        }
        let latticeSpeed = Swift.min(Swift.max(speed / soundSpeed / 3.0.squareRoot(), 0.02), 0.08)
        let units = LatticeUnits(dx: dx, uLattice: latticeSpeed, uPhys: speed, nuPhys: kinematicViscosity)
        let originX = body.min.x - upstream
        let originY = body.center.y - width / 2
        let originZ = ground ? -dx / 2 : body.center.z - height / 2
        return TunnelSetup(grid: grid, units: units, origin: [originX, originY, originZ], road: road)
    }
}

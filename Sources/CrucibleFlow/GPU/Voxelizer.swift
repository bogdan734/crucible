import CrucibleGPU
import CrucibleGeometry
import Foundation
import Metal

/// How the floor of a tunnel behaves: no floor (the domain wraps around), a fixed plate, or a belt moving with the air.
public enum RoadMode: String, Sendable, CaseIterable {
    case none, fixed, moving
}

/// Where the lattice sits in the world.
public struct TunnelLayout: Sendable, Equatable {
    /// Centre of cell (0, 0, 0), metres.
    public var origin: SIMD3<Double>
    /// Cell size, metres.
    public var dx: Double
    public var road: RoadMode

    public init(origin: SIMD3<Double>, dx: Double, road: RoadMode) {
        self.origin = origin
        self.dx = dx
        self.road = road
    }
}

public struct VoxelStats: Sendable, Equatable {
    public let links: Int
    /// Fluid cells shut in between walls that became walls.
    public let sealed: Int
    public let seconds: Double
}

/// Turns the shapes of a `ShapeProgram` into the cells and wall links of a solver, on the GPU. Body b of the
/// program becomes lattice body b + 1; the road is body 15. Running it again after an edit keeps the flow:
/// cells that were walls and are now fluid start at rest.
public final class Voxelizer: @unchecked Sendable {
    private struct Params {
        var nx: UInt32
        var ny: UInt32
        var nz: UInt32
        var road: UInt32
        var origin: SIMD4<Float>
    }

    private let context: GPUContext
    private let program: ShapeProgram
    private let flagsKernel: any MTLComputePipelineState
    private let findSlivers: any MTLComputePipelineState
    private let sealSlivers: any MTLComputePipelineState
    private let countKernel: any MTLComputePipelineState
    private let writeKernel: any MTLComputePipelineState
    private let parameters: any MTLBuffer

    public init(context: GPUContext, program: ShapeProgram) throws(GPUError) {
        guard program.bodies.count < Int(VoxelKernels.roadBody) else {
            throw .compilation("at most \(VoxelKernels.roadBody - 1) bodies, got \(program.bodies.count)")
        }
        self.context = context
        self.program = program
        let source = program.source + VoxelKernels.source
        flagsKernel = try context.pipeline("voxel_flags", source: source)
        findSlivers = try context.pipeline("find_slivers", source: source)
        sealSlivers = try context.pipeline("seal_slivers", source: source)
        countKernel = try context.pipeline("link_count", source: source)
        writeKernel = try context.pipeline("link_write", source: source)
        let values = program.parameters.isEmpty ? [Float(0)] : program.parameters
        guard let buffer = context.device.makeBuffer(bytes: values, length: values.count * 4, options: .storageModeShared)
        else { throw .compilation("cannot allocate shape parameters") }
        parameters = buffer
    }

    /// Marks the cells, builds the wall links in a fixed order, refills uncovered cells and applies the walls.
    @discardableResult
    public func voxelize(_ solver: LBMSolver, layout: TunnelLayout) -> VoxelStats {
        let started = Date()
        let grid = solver.grid
        var params = Params(
            nx: UInt32(grid.nx), ny: UInt32(grid.ny), nz: UInt32(grid.nz), road: layout.road == .none ? 0 : 1,
            origin: SIMD4(SIMD3<Float>(layout.origin), Float(layout.dx)))
        let blocks = (grid.cells + VoxelKernels.blockSize - 1) / VoxelKernels.blockSize
        guard let counts = context.device.makeBuffer(length: 2 * blocks * 4, options: .storageModeShared),
            let slivers = context.device.makeBuffer(length: grid.cells, options: .storageModePrivate),
            let sealedCount = context.device.makeBuffer(length: 4, options: .storageModeShared)
        else { preconditionFailure("cannot allocate voxel buffers") }
        memset(sealedCount.contents(), 0, 4)
        encode { encoder in
            encoder.setComputePipelineState(flagsKernel)
            encoder.setBuffer(solver.flags, offset: 0, index: 0)
            encoder.setBuffer(solver.bodyIDs, offset: 0, index: 1)
            encoder.setBytes(&params, length: MemoryLayout<Params>.stride, index: 2)
            encoder.setBuffer(parameters, offset: 0, index: 3)
            encoder.dispatchThreads(
                MTLSize(width: grid.nx, height: grid.ny, depth: grid.nz),
                threadsPerThreadgroup: MTLSize(width: min(32, grid.nx), height: min(4, grid.ny), depth: 1))
            // Sealing a sliver can make its neighbour one; three rounds catch the slivers of real shapes.
            encoder.setBuffer(slivers, offset: 0, index: 4)
            encoder.setBuffer(sealedCount, offset: 0, index: 5)
            for _ in 0..<3 {
                encoder.setComputePipelineState(findSlivers)
                dispatchCellsFlat(encoder, grid.cells)
                encoder.setComputePipelineState(sealSlivers)
                dispatchCellsFlat(encoder, grid.cells)
            }
            encoder.setComputePipelineState(countKernel)
            encoder.setBuffer(counts, offset: 0, index: 4)
            dispatchBlocks(encoder, blocks)
        }
        let sealed = Int(sealedCount.contents().load(as: UInt32.self))

        let blockCounts = counts.contents().bindMemory(to: UInt32.self, capacity: 2 * blocks)
        var offsets = [UInt32](repeating: 0, count: 2 * blocks)
        var total = 0
        var walled = 0
        for block in 0..<blocks {
            offsets[2 * block] = UInt32(total)
            offsets[2 * block + 1] = UInt32(walled)
            total += Int(blockCounts[2 * block])
            walled += Int(blockCounts[2 * block + 1])
        }
        guard let offsetBuffer = context.device.makeBuffer(bytes: offsets, length: 2 * blocks * 4, options: .storageModeShared),
            let links = context.device.makeBuffer(length: max(total, 1) * MemoryLayout<WallLink>.stride, options: .storageModeShared),
            let starts = context.device.makeBuffer(length: (walled + 1) * 4, options: .storageModeShared),
            let walls = context.device.makeBuffer(length: max(walled, 1) * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        else { preconditionFailure("cannot allocate wall links") }
        starts.contents().bindMemory(to: UInt32.self, capacity: walled + 1)[walled] = UInt32(total)
        encode { encoder in
            encoder.setComputePipelineState(writeKernel)
            encoder.setBuffer(solver.flags, offset: 0, index: 0)
            encoder.setBuffer(solver.bodyIDs, offset: 0, index: 1)
            encoder.setBytes(&params, length: MemoryLayout<Params>.stride, index: 2)
            encoder.setBuffer(parameters, offset: 0, index: 3)
            encoder.setBuffer(offsetBuffer, offset: 0, index: 4)
            encoder.setBuffer(links, offset: 0, index: 5)
            encoder.setBuffer(starts, offset: 0, index: 6)
            encoder.setBuffer(walls, offset: 0, index: 7)
            dispatchBlocks(encoder, blocks)
        }

        let bodies = program.bodies.indices.map { UInt8($0 + 1) } + (layout.road == .none ? [] : [VoxelKernels.roadBody])
        solver.setLinks(buffer: total > 0 ? links : nil, count: total, starts: starts, cells: walled, bodies: bodies, walls: walls)
        solver.refill()
        solver.applyWalls()
        return VoxelStats(links: total, sealed: sealed, seconds: Date().timeIntervalSince(started))
    }

    private func dispatchCellsFlat(_ encoder: any MTLComputeCommandEncoder, _ cells: Int) {
        encoder.dispatchThreads(
            MTLSize(width: cells, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
    }

    private func dispatchBlocks(_ encoder: any MTLComputeCommandEncoder, _ blocks: Int) {
        encoder.dispatchThreadgroups(
            MTLSize(width: blocks, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: VoxelKernels.blockSize, height: 1, depth: 1))
    }

    private func encode(_ body: (any MTLComputeCommandEncoder) -> Void) {
        guard let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            preconditionFailure("Metal command queue is gone")
        }
        body(encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
    }
}

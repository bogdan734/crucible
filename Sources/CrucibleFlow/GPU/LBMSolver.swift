import CrucibleGPU
import Foundation
import Metal

/// The D3Q19 lattice Boltzmann solver on the GPU. Use one instance from one thread at a time.
public final class LBMSolver: @unchecked Sendable {
    private struct KernelParams {
        var nx: UInt32
        var ny: UInt32
        var nz: UInt32
        var parity: UInt32
        var cells: UInt32
        var omega: Float
        var smagorinsky: Float
        var sponge: Float
        var force: SIMD4<Float>
        var inflow: SIMD4<Float>
    }

    private struct KernelBody {
        var velocity: SIMD4<Float>
        var angular: SIMD4<Float>
        var center: SIMD4<Float>
    }

    public let grid: GridSize
    public let storage: Storage
    public let settings: FlowSettings
    public private(set) var timeStep = 0
    /// GPU time of all steps so far, for throughput.
    public private(set) var gpuSeconds = 0.0

    private let context: GPUContext
    private let streamCollide: any MTLComputePipelineState
    private let initializer: any MTLComputePipelineState
    private let snapshotter: any MTLComputePipelineState
    private let wallForces: any MTLComputePipelineState
    private let populations: any MTLBuffer
    private let flags: any MTLBuffer
    private let bodyIDs: any MTLBuffer
    private let bodies: any MTLBuffer
    /// Boundary lanes: [parity][next to inflow, next to outflow][y + ny z] as (u, rho).
    private let lanes: any MTLBuffer
    private var surface: (any MTLBuffer)?
    private var surfaceCount = 0
    private var bodiesWithSurface: [UInt8] = []

    public static func bytesPerCell(_ storage: Storage) -> Int { 19 * storage.bytesPerPopulation + 2 }

    public init(context: GPUContext, grid: GridSize, storage: Storage, settings: FlowSettings, budget: inout GPUBudget) throws {
        try budget.reserve(grid.cells * Self.bytesPerCell(storage))
        self.context = context
        self.grid = grid
        self.storage = storage
        self.settings = settings

        let parabolic: Bool
        if case .parabolicX = settings.inflow { parabolic = true } else { parabolic = false }
        let source = LBMKernels.source(
            storage: storage, collision: settings.collision, les: settings.smagorinsky != nil,
            force: settings.force != .zero, parabolicInflow: parabolic)
        streamCollide = try context.pipeline("stream_collide", source: source)
        initializer = try context.pipeline("initialize", source: source)
        snapshotter = try context.pipeline("snapshot", source: source)
        wallForces = try context.pipeline("wall_forces", source: source)

        let device = context.device
        func buffer(_ length: Int, _ options: MTLResourceOptions) throws -> any MTLBuffer {
            guard let buffer = device.makeBuffer(length: max(length, 16), options: options) else {
                throw LBMError.gpu("cannot allocate \(length) bytes")
            }
            return buffer
        }
        populations = try buffer(grid.cells * 19 * storage.bytesPerPopulation, .storageModePrivate)
        flags = try buffer(grid.cells, .storageModeShared)
        bodyIDs = try buffer(grid.cells, .storageModeShared)
        bodies = try buffer(LBMKernels.maxBodies * MemoryLayout<KernelBody>.stride, .storageModeShared)
        lanes = try buffer(4 * grid.ny * grid.nz * MemoryLayout<SIMD4<Float>>.stride, .storageModeShared)
        memset(flags.contents(), 0, flags.length)
        memset(bodyIDs.contents(), 0, bodyIDs.length)
        memset(bodies.contents(), 0, bodies.length)
    }

    /// Marks every cell, then finds the fluid cells next to moving walls and the wall cells that feel forces.
    public func setCells(
        motions: [UInt8: BodyMotion] = [:], _ cell: (SIMD3<Int>) -> (CellType, UInt8)
    ) throws(LBMError) {
        let count = grid.cells
        let types = flags.contents().bindMemory(to: UInt8.self, capacity: count)
        let ids = bodyIDs.contents().bindMemory(to: UInt8.self, capacity: count)
        for z in 0..<grid.nz {
            for y in 0..<grid.ny {
                for x in 0..<grid.nx {
                    let (type, body) = cell([x, y, z])
                    guard Int(body) < LBMKernels.maxBodies else { throw .tooManyBodies(body) }
                    let n = x + grid.nx * (y + grid.ny * z)
                    types[n] = type.rawValue
                    ids[n] = body
                }
            }
        }
        let table = bodies.contents().bindMemory(to: KernelBody.self, capacity: LBMKernels.maxBodies)
        for id in 0..<LBMKernels.maxBodies { table[id] = KernelBody(velocity: .zero, angular: .zero, center: .zero) }
        for (id, motion) in motions {
            guard Int(id) < LBMKernels.maxBodies else { throw .tooManyBodies(id) }
            table[Int(id)] = KernelBody(
                velocity: SIMD4(SIMD3<Float>(motion.velocity), 0), angular: SIMD4(SIMD3<Float>(motion.angularVelocity), 0),
                center: SIMD4(SIMD3<Float>(motion.center), 0))
        }
        let moving = Set(motions.filter { $0.value.velocity != .zero || $0.value.angularVelocity != .zero }.keys)

        var surfaceCells: [UInt32] = []
        var withSurface = Set<UInt8>()
        for z in 0..<grid.nz {
            for y in 0..<grid.ny {
                for x in 0..<grid.nx {
                    let n = x + grid.nx * (y + grid.ny * z)
                    let solid = types[n] & 3 == CellType.solid.rawValue
                    var touchesFluid = false
                    var touchesMovingWall = false
                    for i in 1..<19 {
                        let c = D3Q19.c[i]
                        let m = wrapped(x + Int(c.x), grid.nx) + grid.nx * (wrapped(y + Int(c.y), grid.ny) + grid.ny * wrapped(z + Int(c.z), grid.nz))
                        let neighbourSolid = types[m] & 3 == CellType.solid.rawValue
                        if !neighbourSolid { touchesFluid = true }
                        if neighbourSolid, moving.contains(ids[m]) { touchesMovingWall = true }
                    }
                    if solid, ids[n] != 0, touchesFluid {
                        surfaceCells.append(UInt32(n))
                        withSurface.insert(ids[n])
                    }
                    if !solid, touchesMovingWall { types[n] |= 16 }
                }
            }
        }
        surfaceCount = surfaceCells.count
        bodiesWithSurface = withSurface.sorted()
        surface = surfaceCells.isEmpty
            ? nil
            : context.device.makeBuffer(bytes: surfaceCells, length: surfaceCells.count * 4, options: .storageModeShared)
    }

    /// Equilibrium everywhere: density 1 and the inflow velocity in fluid, rest in walls; or the given (rho, u) per cell.
    public func initialize(field: [SIMD4<Float>]? = nil) {
        precondition(field == nil || field?.count == grid.cells, "one (rho, ux, uy, uz) per cell")
        let start = SIMD4<Float>(initialVelocity, 1)
        let lane = lanes.contents().bindMemory(to: SIMD4<Float>.self, capacity: 4 * grid.ny * grid.nz)
        for k in 0..<(4 * grid.ny * grid.nz) { lane[k] = start }

        let values = field ?? [SIMD4<Float>(1, 0, 0, 0)]
        let fieldBuffer = context.device.makeBuffer(
            bytes: values, length: values.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        var useField: UInt32 = field == nil ? 0 : 1
        run(initializer, parity: 1) { encoder in
            encoder.setBuffer(fieldBuffer, offset: 0, index: 6)
            encoder.setBytes(&useField, length: 4, index: 7)
            dispatchCells(encoder, pipeline: initializer, size: grid)
        }
        timeStep = 0
        gpuSeconds = 0
    }

    public func step(_ count: Int = 1) {
        var done = 0
        while done < count {
            let chunk = min(count - done, 500)
            guard let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
                preconditionFailure("Metal command queue is gone")
            }
            encoder.setComputePipelineState(streamCollide)
            bindCommon(encoder)
            for k in 0..<chunk {
                var parameters = params(parity: (timeStep + k) % 2)
                encoder.setBytes(&parameters, length: MemoryLayout<KernelParams>.stride, index: 3)
                dispatchCells(encoder, pipeline: streamCollide, size: grid)
            }
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            gpuSeconds += commands.gpuEndTime - commands.gpuStartTime
            timeStep += chunk
            done += chunk
        }
    }

    /// Million lattice cell updates per second over all steps so far.
    public var throughput: Double { gpuSeconds > 0 ? Double(grid.cells) * Double(timeStep) / gpuSeconds / 1e6 : 0 }

    public func snapshot(stride: Int = 1) -> FieldSnapshot {
        let out = GridSize(nx: (grid.nx + stride - 1) / stride, ny: (grid.ny + stride - 1) / stride, nz: (grid.nz + stride - 1) / stride)
        guard let buffer = context.device.makeBuffer(length: out.cells * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        else { preconditionFailure("cannot allocate the snapshot") }
        var step = UInt32(stride)
        run(snapshotter, parity: timeStep % 2) { encoder in
            encoder.setBuffer(buffer, offset: 0, index: 5)
            encoder.setBytes(&step, length: 4, index: 6)
            dispatchCells(encoder, pipeline: snapshotter, size: out)
        }
        let values = buffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: out.cells)
        var rho: [Float] = []
        var u: [SIMD3<Float>] = []
        rho.reserveCapacity(out.cells)
        u.reserveCapacity(out.cells)
        for k in 0..<out.cells {
            rho.append(values[k].w)
            u.append(SIMD3(values[k].x, values[k].y, values[k].z))
        }
        return FieldSnapshot(grid: out, stride: stride, rho: rho, u: u)
    }

    /// Momentum exchange on every body's wall cells for the current step; sums are finished in double precision
    /// in a fixed order, so the same run gives the same bits.
    public func forces() -> [UInt8: Force] {
        guard let surface, surfaceCount > 0 else { return [:] }
        let groups = (surfaceCount + LBMKernels.forceGroupSize - 1) / LBMKernels.forceGroupSize
        let slots = groups * LBMKernels.maxBodies * 2
        guard let partials = context.device.makeBuffer(length: slots * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        else { preconditionFailure("cannot allocate force partials") }
        var count = UInt32(surfaceCount)
        run(wallForces, parity: timeStep % 2) { encoder in
            encoder.setBuffer(surface, offset: 0, index: 5)
            encoder.setBuffer(partials, offset: 0, index: 6)
            encoder.setBytes(&count, length: 4, index: 7)
            encoder.dispatchThreadgroups(
                MTLSize(width: groups, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: LBMKernels.forceGroupSize, height: 1, depth: 1))
        }
        let values = partials.contents().bindMemory(to: SIMD4<Float>.self, capacity: slots)
        var result: [UInt8: Force] = [:]
        for id in bodiesWithSurface {
            var force = SIMD3<Double>.zero
            var torque = SIMD3<Double>.zero
            for group in 0..<groups {
                let base = (group * LBMKernels.maxBodies + Int(id)) * 2
                force += SIMD3<Double>(Double(values[base].x), Double(values[base].y), Double(values[base].z))
                torque += SIMD3<Double>(Double(values[base + 1].x), Double(values[base + 1].y), Double(values[base + 1].z))
            }
            result[id] = Force(force: force, torque: torque)
        }
        return result
    }

    private var initialVelocity: SIMD3<Float> {
        if case .uniform(let u) = settings.inflow { return SIMD3<Float>(u) }
        return .zero
    }

    private func params(parity: Int) -> KernelParams {
        let inflow: SIMD4<Float>
        switch settings.inflow {
        case .uniform(let u): inflow = SIMD4(SIMD3<Float>(u), 0)
        case .parabolicX(let peak): inflow = SIMD4(0, 0, 0, Float(peak))
        }
        let smagorinsky = settings.smagorinsky.map { Float(18 * 2.0.squareRoot() * $0 * $0) } ?? 0
        return KernelParams(
            nx: UInt32(grid.nx), ny: UInt32(grid.ny), nz: UInt32(grid.nz), parity: UInt32(parity),
            cells: UInt32(grid.cells), omega: Float(1 / settings.tau), smagorinsky: smagorinsky, sponge: Float(settings.sponge),
            force: SIMD4(SIMD3<Float>(settings.force), 0), inflow: inflow)
    }

    private func bindCommon(_ encoder: any MTLComputeCommandEncoder) {
        encoder.setBuffer(populations, offset: 0, index: 0)
        encoder.setBuffer(flags, offset: 0, index: 1)
        encoder.setBuffer(bodyIDs, offset: 0, index: 2)
        encoder.setBuffer(bodies, offset: 0, index: 4)
        encoder.setBuffer(lanes, offset: 0, index: 5)
    }

    /// One dispatch in its own command buffer, waited for.
    private func run(
        _ pipeline: any MTLComputePipelineState, parity: Int, _ encode: (any MTLComputeCommandEncoder) -> Void
    ) {
        guard let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
            preconditionFailure("Metal command queue is gone")
        }
        encoder.setComputePipelineState(pipeline)
        bindCommon(encoder)
        var parameters = params(parity: parity)
        encoder.setBytes(&parameters, length: MemoryLayout<KernelParams>.stride, index: 3)
        encode(encoder)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
    }

    private func dispatchCells(_ encoder: any MTLComputeCommandEncoder, pipeline: any MTLComputePipelineState, size: GridSize) {
        let width = min(32, size.nx)
        let height = min(max(1, pipeline.maxTotalThreadsPerThreadgroup / width / 2), size.ny, 4)
        encoder.dispatchThreads(
            MTLSize(width: size.nx, height: size.ny, depth: size.nz),
            threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
    }

    private func wrapped(_ value: Int, _ size: Int) -> Int { (value % size + size) % size }
}

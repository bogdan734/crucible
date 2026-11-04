import CrucibleGPU
import Foundation
import Metal
import simd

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
        var nu: Float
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
    private let wallPass: any MTLComputePipelineState
    private let linkForces: any MTLComputePipelineState
    private let refiller: any MTLComputePipelineState
    private let populations: any MTLBuffer
    let flags: any MTLBuffer
    let bodyIDs: any MTLBuffer
    private let bodies: any MTLBuffer
    /// Boundary lanes: [parity][next to inflow, next to outflow][y + ny z] as (u, rho).
    private let lanes: any MTLBuffer
    private var links: (any MTLBuffer)?
    /// Wall links in use; the walls of every solid cell next to fluid.
    public private(set) var linkCount = 0
    /// Where each wall-adjacent cell's links start, and one past the last link.
    private var starts: (any MTLBuffer)?
    /// Per wall-adjacent cell: unit normal into the fluid and distance to the wall in cells.
    private var walls: (any MTLBuffer)?
    /// Per wall-adjacent cell: how fast its walls slide now, for the wall model.
    private var slips: (any MTLBuffer)?
    private var wallCells = 0
    private var bodiesWithLinks: [UInt8] = []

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
            force: settings.force != .zero, parabolicInflow: parabolic, wallModel: settings.wallModel)
        streamCollide = try context.pipeline("stream_collide", source: source)
        initializer = try context.pipeline("initialize", source: source)
        snapshotter = try context.pipeline("snapshot", source: source)
        wallPass = try context.pipeline("wall_links", source: source)
        linkForces = try context.pipeline("link_forces", source: source)
        refiller = try context.pipeline("refill", source: source)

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

    /// Marks every cell and links each fluid cell to the solid cells next to it. `distance`, signed and positive in
    /// the fluid, in cells from cell centres, places each wall where it cuts its link; without it, or where it does not
    /// change sign along a link, the wall sits halfway.
    public func setCells(
        motions: [UInt8: BodyMotion] = [:], distance: ((SIMD3<Double>) -> Double)? = nil,
        _ cell: (SIMD3<Int>) -> (CellType, UInt8)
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
        try setMotions(motions)

        var found: [WallLink] = []
        var walls: [SIMD4<Float>] = []
        for z in 0..<grid.nz {
            for y in 0..<grid.ny {
                for x in 0..<grid.nx {
                    let n = x + grid.nx * (y + grid.ny * z)
                    guard types[n] & 3 == CellType.fluid.rawValue else { continue }
                    let from = SIMD3<Double>(Double(x), Double(y), Double(z))
                    var away = SIMD3<Double>.zero
                    for d in 1..<19 {
                        let c = D3Q19.c[d]
                        let m = wrapped(x + Int(c.x), grid.nx) + grid.nx * (wrapped(y + Int(c.y), grid.ny) + grid.ny * wrapped(z + Int(c.z), grid.nz))
                        guard types[m] & 3 == CellType.solid.rawValue else { continue }
                        let q = distance.map { Self.crossing(from, SIMD3<Double>(c), $0) } ?? 0.5
                        found.append(WallLink(cell: UInt32(n), direction: UInt8(d), body: ids[m], q: Float16(q)))
                        away -= (d < 7 ? 2 : 1) * SIMD3<Double>(c)
                    }
                    if found.last?.cell == UInt32(n) { walls.append(Self.wallGeometry(at: from, away: away, distance)) }
                }
            }
        }
        setLinks(found, walls: walls)
    }

    /// Unit normal into the fluid and distance to the wall in cells, as the GPU voxelizer finds them: from the gradient
    /// of `distance`, or pointing away from the links with the wall halfway.
    private static func wallGeometry(
        at p: SIMD3<Double>, away: SIMD3<Double>, _ distance: ((SIMD3<Double>) -> Double)?
    ) -> SIMD4<Float> {
        let fallback = SIMD4<Float>(SIMD3<Float>(simd_length(away) > 0 ? simd_normalize(away) : [0, 0, 1]), 0.5)
        guard let distance else { return fallback }
        let h = 0.5
        let gradient = SIMD3<Double>(
            distance(p + [h, 0, 0]) - distance(p - [h, 0, 0]), distance(p + [0, h, 0]) - distance(p - [0, h, 0]),
            distance(p + [0, 0, h]) - distance(p - [0, 0, h])) / (2 * h)
        let size = simd_length(gradient)
        guard size > 1e-3, size.isFinite else { return fallback }
        return SIMD4(SIMD3<Float>(gradient / size), Float(Swift.min(Swift.max(distance(p) / size, 1e-3), 1.75)))
    }

    /// The body motions of the next steps; the centre is the pivot for walls and torque.
    func setMotions(_ motions: [UInt8: BodyMotion]) throws(LBMError) {
        let table = bodies.contents().bindMemory(to: KernelBody.self, capacity: LBMKernels.maxBodies)
        for id in 0..<LBMKernels.maxBodies { table[id] = KernelBody(velocity: .zero, angular: .zero, center: .zero) }
        for (id, motion) in motions {
            guard Int(id) < LBMKernels.maxBodies else { throw .tooManyBodies(id) }
            table[Int(id)] = KernelBody(
                velocity: SIMD4(SIMD3<Float>(motion.velocity), 0), angular: SIMD4(SIMD3<Float>(motion.angularVelocity), 0),
                center: SIMD4(SIMD3<Float>(motion.center), 0))
        }
    }

    /// Links in the order the force sums use: by cell, then by direction; one wall geometry per cell with links.
    func setLinks(_ found: [WallLink], walls: [SIMD4<Float>]) {
        let buffer = found.isEmpty
            ? nil
            : context.device.makeBuffer(bytes: found, length: found.count * MemoryLayout<WallLink>.stride, options: .storageModeShared)
        var firsts: [UInt32] = []
        for k in found.indices where k == 0 || found[k].cell != found[k - 1].cell { firsts.append(UInt32(k)) }
        precondition(firsts.count == walls.count, "one wall geometry per cell with links")
        firsts.append(UInt32(found.count))
        setLinks(
            buffer: buffer, count: found.count,
            starts: context.device.makeBuffer(bytes: firsts, length: firsts.count * 4, options: .storageModeShared),
            cells: firsts.count - 1, bodies: Set(found.map(\.body)).sorted(),
            walls: walls.isEmpty
                ? nil
                : context.device.makeBuffer(bytes: walls, length: walls.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared))
    }

    /// Links already on the GPU, in cell order, with where each cell's links start (and one past the last) and each
    /// such cell's wall normal and distance; `bodies` are the ones `forces()` reports, body 0 never.
    func setLinks(buffer: (any MTLBuffer)?, count: Int, starts: (any MTLBuffer)?, cells: Int, bodies: [UInt8], walls: (any MTLBuffer)?) {
        links = buffer
        linkCount = count
        self.starts = starts
        self.walls = walls
        slips = context.device.makeBuffer(length: Swift.max(cells, 1) * MemoryLayout<SIMD4<Float>>.stride, options: .storageModePrivate)
        if let slips, let commands = context.queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            blit.fill(buffer: slips, range: 0..<slips.length, value: 0)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
        }
        wallCells = cells
        bodiesWithLinks = bodies.filter { $0 != 0 }
    }

    /// The links in use, for checks.
    func wallLinks() -> [WallLink] {
        guard let links, linkCount > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: links.contents().bindMemory(to: WallLink.self, capacity: linkCount), count: linkCount))
    }

    /// Per cell with links, in link order: unit normal into the fluid and distance to the wall in cells; for checks.
    func wallGeometry() -> [SIMD4<Float>] {
        guard let walls, wallCells > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: walls.contents().bindMemory(to: SIMD4<Float>.self, capacity: wallCells), count: wallCells))
    }

    /// Cells marked as uncovered walls start at rest, as if they had come out of the last step in equilibrium.
    func refill() {
        run(refiller, parity: (timeStep + 1) % 2) { encoder in dispatchCells(encoder, pipeline: refiller, size: grid) }
    }

    /// Fraction of the link from `from` along `c` where `distance` changes sign, by bisection; halfway if it does not.
    private static func crossing(_ from: SIMD3<Double>, _ c: SIMD3<Double>, _ distance: (SIMD3<Double>) -> Double) -> Double {
        guard distance(from) > 0, distance(from + c) <= 0 else { return 0.5 }
        var low = 0.0
        var high = 1.0
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if distance(from + middle * c) > 0 { low = middle } else { high = middle }
        }
        return Swift.min(Swift.max((low + high) / 2, 1e-3), 1)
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
        applyWalls()
    }

    /// Writes what the walls send back for the next step; idempotent between steps.
    func applyWalls() {
        guard linkCount > 0 else { return }
        run(wallPass, parity: timeStep % 2) { encoder in encodeWallPass(encoder) }
    }

    private func encodeWallPass(_ encoder: any MTLComputeCommandEncoder) {
        var count = UInt32(wallCells)
        encoder.setBuffer(links, offset: 0, index: 6)
        encoder.setBuffer(starts, offset: 0, index: 7)
        encoder.setBytes(&count, length: 4, index: 8)
        encoder.setBuffer(walls, offset: 0, index: 9)
        encoder.setBuffer(slips, offset: 0, index: 10)
        encoder.dispatchThreads(
            MTLSize(width: wallCells, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: min(wallCells, 128), height: 1, depth: 1))
    }

    public func step(_ count: Int = 1) {
        var done = 0
        while done < count {
            let chunk = min(count - done, 500)
            guard let commands = context.queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else {
                preconditionFailure("Metal command queue is gone")
            }
            bindCommon(encoder)
            for k in 0..<chunk {
                var parameters = params(parity: (timeStep + k) % 2)
                encoder.setComputePipelineState(streamCollide)
                encoder.setBytes(&parameters, length: MemoryLayout<KernelParams>.stride, index: 3)
                dispatchCells(encoder, pipeline: streamCollide, size: grid)
                guard linkCount > 0 else { continue }
                var next = params(parity: (timeStep + k + 1) % 2)
                encoder.setComputePipelineState(wallPass)
                encoder.setBytes(&next, length: MemoryLayout<KernelParams>.stride, index: 3)
                encodeWallPass(encoder)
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

    /// Momentum exchange over every body's wall links for the current step; sums are finished in double precision
    /// in a fixed order, so the same run gives the same bits. Body 0 (walls that are no body) is left out.
    public func forces() -> [UInt8: Force] {
        guard let links, linkCount > 0 else { return [:] }
        let groups = (linkCount + LBMKernels.forceGroupSize - 1) / LBMKernels.forceGroupSize
        let slots = groups * LBMKernels.maxBodies * 2
        guard let partials = context.device.makeBuffer(length: slots * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        else { preconditionFailure("cannot allocate force partials") }
        var count = UInt32(linkCount)
        run(linkForces, parity: timeStep % 2) { encoder in
            encoder.setBuffer(links, offset: 0, index: 6)
            encoder.setBytes(&count, length: 4, index: 7)
            encoder.setBuffer(partials, offset: 0, index: 8)
            encoder.dispatchThreadgroups(
                MTLSize(width: groups, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: LBMKernels.forceGroupSize, height: 1, depth: 1))
        }
        let values = partials.contents().bindMemory(to: SIMD4<Float>.self, capacity: slots)
        var result: [UInt8: Force] = [:]
        for id in bodiesWithLinks {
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
            force: SIMD4(SIMD3<Float>(settings.force), 0), inflow: inflow, nu: Float((settings.tau - 0.5) / 3))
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

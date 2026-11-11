import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleFlow

@Suite(.serialized) struct VoxelizerTests {
    let context: GPUContext
    let registry = ShapeKinds.registry

    init() throws { context = try GPUContext() }

    private func solver(_ grid: GridSize, inflow: Double = 0) throws -> LBMSolver {
        var budget = context.defaultBudget()
        let settings = FlowSettings(tau: 0.6, collision: .trt, smagorinsky: 0.17, inflow: .uniform([inflow, 0, 0]))
        return try LBMSolver(context: context, grid: grid, storage: .fp32, settings: settings, budget: &budget)
    }

    private func sphere(radius: Double, centre: SIMD3<Double>) throws -> ShapeProgram {
        var graph = ModelGraph()
        let ball = Component(
            id: "ball", kind: "sphere", name: "ball",
            values: ["radius": .number(radius), "x": .number(centre.x), "y": .number(centre.y), "z": .number(centre.z)])
        graph = try graph.applying(.add(ball), registry: registry).graph
        return try ShapeCompiler.compile(graph, bodies: ["ball"], registry: registry)
    }

    private let grid = GridSize(nx: 48, ny: 40, nz: 40)
    private let layout = TunnelLayout(origin: .zero, dx: 0.05, road: .none)
    /// No cell centre lies within 6e-4 m of this sphere, so float and double agree on every cell.
    private let radius = 0.513
    private let centre = SIMD3<Double>(1.2, 1.0, 1.0)

    @Test func sphereMatchesClosure() throws {
        let gpu = try solver(grid)
        try Voxelizer(context: context, program: try sphere(radius: radius, centre: centre)).voxelize(gpu, layout: layout)
        let cpu = try solver(grid)
        let wall = { (p: SIMD3<Double>) in simd_length(p * 0.05 - centre) / 0.05 - radius / 0.05 }
        try cpu.setCells(distance: wall) { p in
            if p.x == 0 { return (.inflow, 0) }
            if p.x == grid.nx - 1 { return (.outflow, 0) }
            return wall(SIMD3<Double>(p)) <= 0 ? (.solid, 1) : (.fluid, 0)
        }
        let count = grid.cells
        let gpuFlags = UnsafeBufferPointer(start: gpu.flags.contents().bindMemory(to: UInt8.self, capacity: count), count: count)
        let cpuFlags = UnsafeBufferPointer(start: cpu.flags.contents().bindMemory(to: UInt8.self, capacity: count), count: count)
        #expect(zip(gpuFlags, cpuFlags).allSatisfy { $0 & 3 == $1 & 3 })
        let gpuLinks = gpu.wallLinks()
        let cpuLinks = cpu.wallLinks()
        #expect(gpuLinks.count == cpuLinks.count && gpuLinks.count > 1000)
        #expect(zip(gpuLinks, cpuLinks).allSatisfy { $0.cell == $1.cell && $0.direction == $1.direction && $0.body == $1.body })
        let walls = zip(gpu.wallGeometry(), cpu.wallGeometry()).map { simd_length($0 - $1) }
        #expect(walls.count == Set(cpuLinks.map(\.cell)).count && (walls.max() ?? 1) < 2e-3, "wall geometry differs by \(walls.max() ?? 1)")
    }

    @Test func qMatchesAnalyticSphere() throws {
        let gpu = try solver(grid)
        try Voxelizer(context: context, program: try sphere(radius: radius, centre: centre)).voxelize(gpu, layout: layout)
        var worst = 0.0
        for link in gpu.wallLinks() {
            let n = Int(link.cell)
            let a = SIMD3<Double>(Double(n % grid.nx), Double((n / grid.nx) % grid.ny), Double(n / (grid.nx * grid.ny))) * 0.05
            let c = SIMD3<Double>(D3Q19.c[Int(link.direction)]) * 0.05
            // |a + t c - centre| = radius, the root in (0, 1].
            let m = a - centre
            let (qa, qb, qc) = (simd_dot(c, c), 2 * simd_dot(m, c), simd_dot(m, m) - radius * radius)
            let t = (-qb - (qb * qb - 4 * qa * qc).squareRoot()) / (2 * qa)
            worst = max(worst, abs(Double(link.q) - t))
        }
        #expect(worst < 1e-3, "largest q error \(worst)")
    }

    @Test func linkOrderStable() throws {
        let program = try sphere(radius: radius, centre: centre)
        let first = try solver(grid)
        try Voxelizer(context: context, program: program).voxelize(first, layout: layout)
        let second = try solver(grid)
        try Voxelizer(context: context, program: program).voxelize(second, layout: layout)
        let links = first.wallLinks()
        #expect(links == second.wallLinks())
        #expect(zip(links, links.dropFirst()).allSatisfy { ($0.cell, $0.direction) < ($1.cell, $1.direction) })
    }

    @Test func revoxelizeTenMillionUnder50ms() throws {
        let big = GridSize(nx: 256, ny: 200, nz: 200)
        let gpu = try solver(big)
        let wide = TunnelLayout(origin: .zero, dx: 0.02, road: .moving)
        var graph = ModelGraph()
        let body = Component(
            id: "car", kind: "box", name: "car",
            values: [
                "x": .number(2.5), "y": .number(2), "z": .number(1), "sizeX": .number(4.4), "sizeY": .number(1.8),
                "sizeZ": .number(1.4), "round": .number(0.15),
            ])
        graph = try graph.applying(.add(body), registry: registry).graph
        try Voxelizer(context: context, program: try ShapeCompiler.compile(graph, bodies: ["car"], registry: registry))
            .voxelize(gpu, layout: wide)
        graph = try graph.applying(.set("car", "sizeZ", .number(1.3)), registry: registry).graph
        let edited = try Voxelizer(context: context, program: try ShapeCompiler.compile(graph, bodies: ["car"], registry: registry))
        // Best of ten, so other work at the same moment does not decide the result: the CAD suites keep every core busy with
        // FreeCAD for a minute and more while this runs, and three tries were not always enough to find a quiet one.
        let stats = (0..<10).map { _ in edited.voxelize(gpu, layout: wide) }.min { $0.seconds < $1.seconds }!
        #expect(stats.seconds < 0.05, "re-voxelizing \(big.cells) cells took \(stats.seconds) s")
        #expect(stats.links > 10_000)
    }

    @Test func refilledCellsFinite() throws {
        let gpu = try solver(grid, inflow: 0.03)
        try Voxelizer(context: context, program: try sphere(radius: radius, centre: centre)).voxelize(gpu, layout: layout)
        gpu.initialize()
        gpu.step(300)
        try Voxelizer(context: context, program: try sphere(radius: 0.3, centre: centre)).voxelize(gpu, layout: layout)
        gpu.step(300)
        let field = gpu.snapshot()
        let fluid = field.rho.indices.filter { field.rho[$0] > 0 }
        #expect(fluid.allSatisfy { field.rho[$0].isFinite && abs(field.rho[$0] - 1) < 0.1 && simd_length(field.u[$0]) < 0.2 })
        #expect(fluid.count > grid.cells * 9 / 10)
    }

    /// Each wall geometry with the cell it belongs to, in link order.
    private func wallCells(_ solver: LBMSolver) -> [(cell: SIMD3<Double>, wall: SIMD4<Float>)] {
        var cells: [Int] = []
        for link in solver.wallLinks() where cells.last != Int(link.cell) { cells.append(Int(link.cell)) }
        let walls = solver.wallGeometry()
        precondition(cells.count == walls.count)
        return zip(cells, walls).map { n, wall in
            let g = solver.grid
            return (SIMD3<Double>(Double(n % g.nx), Double((n / g.nx) % g.ny), Double(n / (g.nx * g.ny))), wall)
        }
    }

    @Test func sphereNormalsMatchAnalytic() throws {
        let gpu = try solver(grid)
        try Voxelizer(context: context, program: try sphere(radius: radius, centre: centre)).voxelize(gpu, layout: layout)
        var worst = 0.0
        for (cell, wall) in wallCells(gpu) {
            let exact = simd_normalize(cell * 0.05 - centre)
            worst = max(worst, acos(min(1, simd_dot(exact, SIMD3<Double>(SIMD3<Float>(wall.x, wall.y, wall.z))))) * 180 / .pi)
        }
        #expect(worst < 2, "largest normal error \(worst)°")
    }

    @Test func sphereWallDistanceMatches() throws {
        let gpu = try solver(grid)
        try Voxelizer(context: context, program: try sphere(radius: radius, centre: centre)).voxelize(gpu, layout: layout)
        let walls = wallCells(gpu)
        let worst = walls.map { abs(Double($0.wall.w) - (simd_length($0.cell * 0.05 - centre) - radius) / 0.05) }.max() ?? 1
        #expect(walls.count > 500 && worst < 0.02, "largest distance error \(worst) cells")
    }

    @Test func roadNormalsVertical() throws {
        let gpu = try solver(grid)
        let road = TunnelLayout(origin: [0, 0, -0.025], dx: 0.05, road: .fixed)
        try Voxelizer(context: context, program: try sphere(radius: radius, centre: centre)).voxelize(gpu, layout: road)
        let walls = wallCells(gpu)
        let floor = walls.filter { $0.cell.z == 1 }
        let ceiling = walls.filter { $0.cell.z == Double(grid.nz - 2) }
        #expect(floor.count == grid.nx * grid.ny - 2 * grid.ny && ceiling.count == floor.count)
        #expect(floor.allSatisfy { abs($0.wall.z - 1) < 1e-5 && abs($0.wall.w - 0.5) < 1e-4 })
        #expect(ceiling.allSatisfy { abs($0.wall.z + 1) < 1e-5 && abs($0.wall.w - 0.5) < 1e-4 })
    }
}

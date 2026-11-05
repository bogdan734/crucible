import CrucibleCore
import CrucibleGPU
import Foundation
import simd

/// The solid of one shape node as it stands in the world.
public struct PartExtent: Sendable, Equatable {
    public let id: ComponentID
    /// The box around the part's solid in world metres; `AABB.empty` when the part has no solid.
    public let bounds: AABB
    /// Cubic metres, counted on a grid of 40 cells a side in `bounds`: a skin thinner than a cell comes out near zero.
    public let volume: Double
    /// No ray reached some side of the part, so `bounds` keeps the wider box of the compiler on that side.
    public let approximate: Bool
}

/// Measures a model on the GPU the way an engineer would with a caliper: where each part really ends, how much
/// of it there is, and what stands at any point. The numbers come from the same shape program the wind tunnel
/// voxelizes, so what the chat is told is what the flow sees.
public final class SceneProbe: @unchecked Sendable {
    /// Rays on a side of the first lattice laid over each face of a part's box.
    static let lattice = 48
    /// Each pass zooms into the best ray's neighbourhood with a lattice of this many rays a side.
    static let zoomLattice = 12
    static let zoomPasses = 3
    static let volumeGrid = 40

    let context: GPUContext

    public init(context: GPUContext) { self.context = context }

    public convenience init() throws(GPUError) { self.init(context: try GPUContext()) }

    /// The tight box and volume of every shape node of the model. Rays from outside meet each face of a part's
    /// box at the first surface they reach, then zoom in on the best one, so the box is true to a few micrometres on
    /// any smooth or flat part; a part also reaches as far as the parts added to it, which rays may slip between.
    public func extents(_ graph: ModelGraph, registry: ComponentRegistry) throws -> [ComponentID: PartExtent] {
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        guard !program.nodes.isEmpty else { return [:] }
        let sampler = try ShapeSampler(context: context, program: program)
        var parts = program.nodes.indices.map { measure($0, of: program, with: sampler) }
        let position = Dictionary(uniqueKeysWithValues: program.nodes.enumerated().map { ($1, $0) })
        for index in program.nodes.indices.reversed() {
            let id = program.nodes[index]
            guard let parent = graph.components[id]?.parent, let up = position[parent],
                graph.value(of: id, key: "mode", registry: registry) == .choice("add")
            else { continue }
            parts[up].bounds = parts[up].bounds.union(parts[index].bounds)
        }
        return Dictionary(uniqueKeysWithValues: parts.map { ($0.id, PartExtent(id: $0.id, bounds: $0.bounds, volume: $0.volume, approximate: $0.approximate)) })
    }

    /// The distance to the nearest body at each point, negative inside, and which body it is.
    public func samples(_ points: [SIMD3<Float>], in graph: ModelGraph, registry: ComponentRegistry) throws -> [(distance: Float, body: ComponentID?)] {
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        guard !program.bodies.isEmpty else { return points.map { _ in (1e9, nil) } }
        let sampler = try ShapeSampler(context: context, program: program)
        return sampler.scene(points).map { ($0.distance, $0.body >= 0 ? program.bodies[$0.body].id : nil) }
    }

    /// The distance to one node's own solid at each point, negative inside.
    public func samples(of node: ComponentID, _ points: [SIMD3<Float>], in graph: ModelGraph, registry: ComponentRegistry) throws -> [Float] {
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        guard let index = program.nodes.firstIndex(of: node) else { throw ShapeError.unknownComponent(node) }
        return try ShapeSampler(context: context, program: program).distances(ofNode: index, points)
    }

    /// Cubic metres of everything solid in the scene: one point at a place of its own in each of about `cells` cubic cells
    /// laid over the bodies' box. A part thinner than a cell is not rounded to whole cells that way, and the same scene
    /// always gives the same number.
    public func volume(in graph: ModelGraph, registry: ComponentRegistry, cells: Int = 1 << 21) throws -> Double {
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        guard !program.bodies.isEmpty, !program.bounds.isEmpty else { return 0 }
        let box = program.bounds
        let whole = box.size.x * box.size.y * box.size.z
        guard whole > 0 else { return 0 }
        let edge = cbrt(whole / Double(cells))
        let counts = SIMD3<Int>(
            max(1, Int((box.size.x / edge).rounded())), max(1, Int((box.size.y / edge).rounded())), max(1, Int((box.size.z / edge).rounded())))
        let sampler = try ShapeSampler(context: context, program: program)
        let solid = sampler.distances(Self.grid(of: box, counts: counts, scatter: true)).filter { $0 <= 0 }.count
        return Double(solid) / Double(counts.x * counts.y * counts.z) * whole
    }

    // MARK: Measuring one node

    private struct Measured {
        let id: ComponentID
        var bounds: AABB
        let volume: Double
        let approximate: Bool
    }

    private func measure(_ index: Int, of program: ShapeProgram, with sampler: ShapeSampler) -> Measured {
        let id = program.nodes[index]
        let box = program.nodeBounds[index]
        guard !box.isEmpty else { return Measured(id: id, bounds: .empty, volume: 0, approximate: false) }
        var faces = (0..<6).map { Face(axis: $0 / 2, high: $0 % 2 == 1, box: box) }
        for pass in 0...Self.zoomPasses {
            let count = pass == 0 ? Self.lattice : Self.zoomLattice
            let rays = faces.flatMap { $0.rays(count: count) }
            let hits = sampler.trace(node: index, rays)
            for k in faces.indices {
                faces[k].take(Array(hits[k * count * count..<(k + 1) * count * count]), count: count)
            }
        }
        var bounds = box
        var reached = 0
        for face in faces {
            guard let extreme = face.extreme else { continue }
            reached += 1
            if face.high { bounds.max[face.axis] = extreme } else { bounds.min[face.axis] = extreme }
        }
        guard reached > 0 else { return Measured(id: id, bounds: .empty, volume: 0, approximate: false) }
        let inside = sampler.distances(ofNode: index, Self.grid(of: bounds, counts: SIMD3(repeating: Self.volumeGrid))).filter { $0 <= 0 }.count
        let cells = Self.volumeGrid * Self.volumeGrid * Self.volumeGrid
        let volume = Double(inside) / Double(cells) * bounds.size.x * bounds.size.y * bounds.size.z
        return Measured(id: id, bounds: bounds, volume: volume, approximate: reached < 6)
    }

    /// A point in each of `counts` equal cells of the box: its centre, or with `scatter` a place of its own, the same on every run.
    private static func grid(of box: AABB, counts: SIMD3<Int>, scatter: Bool = false) -> [SIMD3<Float>] {
        let step = box.size / SIMD3<Double>(counts)
        var points: [SIMD3<Float>] = []
        points.reserveCapacity(counts.x * counts.y * counts.z)
        for k in 0..<counts.z {
            for j in 0..<counts.y {
                for i in 0..<counts.x {
                    let inside = scatter ? SIMD3(unit(i, j, k, 0), unit(i, j, k, 1), unit(i, j, k, 2)) : SIMD3(repeating: 0.5)
                    points.append(SIMD3<Float>(box.min + (SIMD3<Double>(Double(i), Double(j), Double(k)) + inside) * step))
                }
            }
        }
        return points
    }

    /// A number in [0, 1) that depends only on the cell and the axis (a 64-bit mixing function).
    private static func unit(_ i: Int, _ j: Int, _ k: Int, _ axis: Int) -> Double {
        var h = UInt64(truncatingIfNeeded: i) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(truncatingIfNeeded: j) &* 0xC2B2_AE3D_27D4_EB4F
        h ^= UInt64(truncatingIfNeeded: k) &* 0x1656_67B1_9E37_79F9 ^ UInt64(axis) &* 0x27D4_EB2F_1656_67C5
        h ^= h >> 33
        h = h &* 0xFF51_AFD7_ED55_8CCD
        h ^= h >> 33
        h = h &* 0xC4CE_B9FE_1A85_EC53
        h ^= h >> 33
        return Double(h >> 11) / Double(1 << 53)
    }

    /// One side of a part's box: the rays that look for the part's surface from outside, and the best one so far.
    private struct Face {
        let axis: Int
        let high: Bool
        let reach: Double
        let start: Double
        var low: SIMD2<Double>
        var up: SIMD2<Double>
        var extreme: Double?

        init(axis: Int, high: Bool, box: AABB) {
            self.axis = axis
            self.high = high
            let margin = 0.02 * box.size[axis] + 1e-3
            start = high ? box.max[axis] + margin : box.min[axis] - margin
            reach = box.size[axis] + 2 * margin + 1e-3
            let (b, c) = ((axis + 1) % 3, (axis + 2) % 3)
            low = [box.min[b], box.min[c]]
            up = [box.max[b], box.max[c]]
        }

        private func position(_ k: Int, count: Int) -> SIMD2<Double> {
            let (i, j) = (k / count, k % count)
            let fraction = SIMD2<Double>((Double(i) + 0.5) / Double(count), (Double(j) + 0.5) / Double(count))
            return low + fraction * (up - low)
        }

        func rays(count: Int) -> [ShapeSampler.Ray] {
            let (b, c) = ((axis + 1) % 3, (axis + 2) % 3)
            var direction = SIMD3<Float>(repeating: 0)
            direction[axis] = high ? -1 : 1
            return (0..<count * count).map { k in
                let across = position(k, count: count)
                var origin = SIMD3<Double>(repeating: 0)
                origin[axis] = start
                origin[b] = across.x
                origin[c] = across.y
                return ShapeSampler.Ray(origin: SIMD3<Float>(origin), direction: direction, limit: Float(reach))
            }
        }

        /// Keeps the best of the hits and zooms the search into its neighbourhood.
        mutating func take(_ hits: [Float?], count: Int) {
            var best: (coordinate: Double, at: SIMD2<Double>)?
            for (k, hit) in hits.enumerated() {
                guard let travelled = hit else { continue }
                let coordinate = high ? start - Double(travelled) : start + Double(travelled)
                if best == nil || (high ? coordinate > best!.coordinate : coordinate < best!.coordinate) {
                    best = (coordinate, position(k, count: count))
                }
            }
            guard let best else { return }
            if extreme == nil || (high ? best.coordinate > extreme! : best.coordinate < extreme!) { extreme = best.coordinate }
            let step = (up - low) / Double(count)
            low = best.at - 1.5 * step
            up = best.at + 1.5 * step
        }
    }
}

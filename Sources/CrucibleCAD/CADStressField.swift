import Foundation
import simd

/// The von Mises stress at the nodes of the mesh a stress study solved: where each node stands in the part's frame, millimetres, and the
/// stress there, megapascals. What a plot colours the part by.
public struct CADStressField: Equatable, Sendable {
    public let points: [SIMD3<Float>]
    public let values: [Float]

    public init(points: [SIMD3<Float>], values: [Float]) {
        precondition(points.count == values.count, "a stress at every node")
        self.points = points
        self.values = values
    }

    /// The engine's file: little-endian float32 rows of x, y, z and the stress.
    public init(file: URL) throws {
        let data = try Data(contentsOf: file)
        let row = 4 * MemoryLayout<Float>.size
        guard !data.isEmpty, data.count % row == 0 else { throw CADError.failed("\(file.lastPathComponent) is not rows of four numbers") }
        var points: [SIMD3<Float>] = [], values: [Float] = []
        points.reserveCapacity(data.count / row)
        values.reserveCapacity(data.count / row)
        data.withUnsafeBytes { bytes in
            func number(_ index: Int) -> Float { Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self))) }
            for node in 0..<data.count / row {
                points.append([number(node * 4), number(node * 4 + 1), number(node * 4 + 2)])
                values.append(number(node * 4 + 3))
            }
        }
        self.init(points: points, values: values)
    }

    public var maximum: Float { values.max() ?? 0 }

    /// The stress at each of `vertices` (millimetres): that of the node nearest to it.
    public func values(at vertices: [SIMD3<Float>]) -> [Float] {
        let grid = NodeGrid(points)
        return vertices.map { values[grid.nearest(to: $0)] }
    }
}

/// Points binned in cubes, so that the nearest of them to a place is found among the cubes round it.
private struct NodeGrid {
    private let points: [SIMD3<Float>]
    private let low: SIMD3<Float>
    private let side: Float
    private var cells: [SIMD3<Int32>: [Int]] = [:]

    init(_ points: [SIMD3<Float>]) {
        self.points = points
        low = points.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) }
        let high = points.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) }
        // About one node to a cube where the nodes are packed along the surface: the cube holds the part's volume over the node count.
        let extent = simd_max(high - low, SIMD3<Float>(repeating: 1e-6))
        side = Swift.max(Float(cbrt(Double(extent.x * extent.y * extent.z) / Double(Swift.max(points.count, 1)))), simd_reduce_max(extent) / 64)
        for (index, point) in points.enumerated() { cells[cell(of: point), default: []].append(index) }
    }

    private func cell(of point: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>(((point - low) / side).rounded(.down)) }

    /// The index of the point nearest to `place`: the rings of cubes round its own are searched outward until the ring is farther than
    /// the best point found.
    func nearest(to place: SIMD3<Float>) -> Int {
        let home = cell(of: place)
        var best = 0
        var distance = Float.infinity
        var ring: Int32 = 0
        while true {
            for x in -ring...ring {
                for y in -ring...ring {
                    for z in -ring...ring where Swift.max(abs(x), abs(y), abs(z)) == ring {
                        guard let found = cells[home &+ SIMD3(x, y, z)] else { continue }
                        for index in found {
                            let d = simd_length_squared(points[index] - place)
                            if d < distance { (best, distance) = (index, d) }
                        }
                    }
                }
            }
            // A point in a farther ring is at least `ring` cubes' sides away less the place's own offset within its cube.
            if distance.isFinite, distance.squareRoot() <= Float(ring) * side { return best }
            ring += 1
            if ring > 4096 { return best }
        }
    }
}

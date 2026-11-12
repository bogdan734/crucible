import Foundation
import simd

/// A grain: a cylinder of propellant of a radius and length, cased round its outside, with a port through its length and none, one or
/// both of its ends left to burn. It burns back from every surface that burns at the same rate, so what is left at a web of w is what
/// lies farther than w from them.
public struct RocketGrain: Hashable, Sendable {
    public var radius: Double
    public var length: Double
    public var port: RocketPort
    public var burningEnds: Int

    public init(radius: Double, length: Double, port: RocketPort, burningEnds: Int) {
        self.radius = radius
        self.length = length
        self.port = port
        self.burningEnds = burningEnds
    }

    /// The grain at a web burnt: m² of burning surface, m² of port across it, m³ of propellant left.
    public struct State: Equatable, Sendable {
        public var burningArea: Double
        public var portArea: Double
        public var volume: Double
    }

    /// The grain's cross-section on a grid of 512 cells a side, the port's distance at each corner and centre, ready to be read at any
    /// web.
    public func regression() -> Regression { Regression(self) }

    /// The burning perimeter and port of a grain's section at any web, by the contour of the port's distance at that web on four
    /// triangles of each cell (marching triangles, linear on each): only the cells the contour can cross are worked at each web, found
    /// by their least and greatest distance, which differ by no more than a cell's diagonal.
    public struct Regression: Sendable {
        public let grain: RocketGrain
        /// m: the web at which the grain is burnt through.
        public let web: Double
        private static let cells = 512
        private let size: Double
        /// The distance from the port and from the casing at each cell's four corners and centre, five to a cell.
        private let port: [Double]
        private let wall: [Double]
        /// Cells wholly inside the casing by their greatest distance from the port, and by their least.
        private let byGreatest: [(distance: Double, cell: Int)]
        private let byLeast: [(distance: Double, cell: Int)]
        /// Cells the casing crosses, with the share of each inside it.
        private let rim: [(cell: Int, inside: Double)]

        init(_ grain: RocketGrain) {
            let (count, radius) = (Self.cells, grain.radius)
            let size = 2 * radius / Double(count)
            func at(_ i: Double, _ j: Double) -> SIMD2<Double> { SIMD2(-radius + i * size, -radius + j * size) }
            var corners = [Double](repeating: 0, count: (count + 1) * (count + 1)), casing = corners
            for j in 0...count {
                for i in 0...count {
                    let point = at(Double(i), Double(j))
                    corners[j * (count + 1) + i] = grain.port.distance(point)
                    casing[j * (count + 1) + i] = (point * point).sum().squareRoot() - radius
                }
            }
            var (port, wall) = ([Double](repeating: 0, count: 5 * count * count), [Double](repeating: 0, count: 5 * count * count))
            var (greatest, least, rim): ([(Double, Int)], [(Double, Int)], [(Int, Double)]) = ([], [], [])
            for j in 0..<count {
                for i in 0..<count {
                    let cell = j * count + i, centre = at(Double(i) + 0.5, Double(j) + 0.5)
                    let indices = [j * (count + 1) + i, j * (count + 1) + i + 1, (j + 1) * (count + 1) + i + 1, (j + 1) * (count + 1) + i]
                    for (k, index) in indices.enumerated() { (port[5 * cell + k], wall[5 * cell + k]) = (corners[index], casing[index]) }
                    (port[5 * cell + 4], wall[5 * cell + 4]) = (grain.port.distance(centre), (centre * centre).sum().squareRoot() - radius)
                    let (low, high) = (port[5 * cell..<5 * cell + 5].min()!, port[5 * cell..<5 * cell + 5].max()!)
                    let outermost = wall[5 * cell..<5 * cell + 5].max()!, innermost = wall[5 * cell..<5 * cell + 5].min()!
                    if outermost < 0 {
                        greatest.append((high, cell))
                        least.append((low, cell))
                    } else if innermost <= 0 {
                        rim.append((cell, Self.cut(wall, cell, offset: 0, casing: nil).area))
                    }
                }
            }
            let around = (0..<4096).map { grain.port.distance(SIMD2(radius * cos(Double($0) * .pi / 2048), radius * sin(Double($0) * .pi / 2048))) }
            let throughEnds = grain.burningEnds > 0 ? grain.length / Double(grain.burningEnds) : .infinity
            (self.grain, self.size, self.port, self.wall, self.rim) = (grain, size, port, wall, rim)
            (byGreatest, byLeast) = (greatest.sorted { $0.0 < $1.0 }, least.sorted { $0.0 < $1.0 })
            web = min(around.max()!, throughEnds)
        }

        /// The grain at `web` m burnt; nothing is left past its web.
        public func at(web burnt: Double) -> State {
            let casingArea = Double.pi * grain.radius * grain.radius
            let length = grain.length - Double(grain.burningEnds) * burnt
            guard burnt <= web, length > 0 else { return State(burningArea: 0, portArea: casingArea, volume: 0) }
            /// The first index of `sorted` whose distance is above `value`.
            func above(_ value: Double, in sorted: [(distance: Double, cell: Int)]) -> Int {
                var (low, high) = (0, sorted.count)
                while low < high {
                    let middle = (low + high) / 2
                    if sorted[middle].distance <= value { low = middle + 1 } else { high = middle }
                }
                return low
            }
            var (area, perimeter) = (Double(above(burnt, in: byGreatest)), 0.0)
            for entry in byLeast[above(burnt - 1.5 * size, in: byLeast)..<above(burnt, in: byLeast)] {
                guard (0..<5).contains(where: { port[5 * entry.cell + $0] > burnt }) else { continue }
                let found = Self.cut(port, entry.cell, offset: burnt, casing: nil)
                (area, perimeter) = (area + found.area, perimeter + found.length)
            }
            for (cell, inside) in rim {
                let values = port[5 * cell..<5 * cell + 5]
                if values.max()! <= burnt {
                    area += inside
                } else if values.min()! <= burnt {
                    let found = Self.cut(port, cell, offset: burnt, casing: wall)
                    (area, perimeter) = (area + found.area, perimeter + found.length)
                }
            }
            let left = casingArea - area * size * size
            return State(burningArea: perimeter * size * length + Double(grain.burningEnds) * left, portArea: area * size * size, volume: left * length)
        }

        /// The unit cell `cell` of `values` (five to a cell: corners round, then centre) less `offset`: the share of it at or below
        /// nought, and inside the casing when `casing` is given, and the length of its nought contour, inside the casing when given, both
        /// on the cell's four triangles about its centre.
        private static func cut(_ values: [Double], _ cell: Int, offset: Double, casing: [Double]?) -> (area: Double, length: Double) {
            let corners: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1), SIMD2(0.5, 0.5)]
            var (area, length) = (0.0, 0.0)
            for side in 0..<4 {
                let (a, b) = (side, (side + 1) % 4)
                let burning = SIMD3(values[5 * cell + a], values[5 * cell + b], values[5 * cell + 4]) - offset
                var filled = burning
                if let casing { filled = simd_max(burning, SIMD3(casing[5 * cell + a], casing[5 * cell + b], casing[5 * cell + 4])) }
                area += 0.25 * share(filled)
                guard let (from, to) = contour(burning, corners[a], corners[b], corners[4]) else { continue }
                if let casing {
                    // The contour counts where its middle is inside the casing.
                    let wallAt = SIMD3(casing[5 * cell + a], casing[5 * cell + b], casing[5 * cell + 4])
                    guard (weights((from + to) / 2, corners[a], corners[b], corners[4]) * wallAt).sum() < 0 else { continue }
                }
                length += ((to - from) * (to - from)).sum().squareRoot()
            }
            return (area, length)
        }

        /// The share of a triangle where a linear function of corner values `v` is at or below nought.
        private static func share(_ v: SIMD3<Double>) -> Double {
            let below = (v.x <= 0 ? 1 : 0) + (v.y <= 0 ? 1 : 0) + (v.z <= 0 ? 1 : 0)
            if below == 3 { return 1 }
            if below == 0 { return 0 }
            // The corner alone on its side, and the two others.
            let alone = below == 1 ? (v.x <= 0 ? 0 : v.y <= 0 ? 1 : 2) : (v.x > 0 ? 0 : v.y > 0 ? 1 : 2)
            let (p, q) = ((alone + 1) % 3, (alone + 2) % 3)
            let corner = v[alone] / (v[alone] - v[p]) * (v[alone] / (v[alone] - v[q]))
            return below == 1 ? corner : 1 - corner
        }

        /// The segment where a linear function of `v` at the triangle's corners `a`, `b`, `c` is nought, when it crosses the triangle.
        private static func contour(_ v: SIMD3<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> (SIMD2<Double>, SIMD2<Double>)? {
            let points = [a, b, c]
            var ends: [SIMD2<Double>] = []
            for (i, j) in [(0, 1), (1, 2), (2, 0)] where (v[i] <= 0) != (v[j] <= 0) {
                ends.append(points[i] + (points[j] - points[i]) * (v[i] / (v[i] - v[j])))
            }
            return ends.count == 2 ? (ends[0], ends[1]) : nil
        }

        /// The barycentric weights of `point` in the triangle `a`, `b`, `c`.
        private static func weights(_ point: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> SIMD3<Double> {
            let whole = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
            let wb = ((point.x - a.x) * (c.y - a.y) - (c.x - a.x) * (point.y - a.y)) / whole
            let wc = ((b.x - a.x) * (point.y - a.y) - (point.x - a.x) * (b.y - a.y)) / whole
            return SIMD3(1 - wb - wc, wb, wc)
        }
    }
}

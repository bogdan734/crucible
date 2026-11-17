import Foundation
import simd

/// A structured C-grid round a two-dimensional section whose sharp trailing edge is at (1, 0), one cell deep in z, as OpenFOAM's
/// polyMesh. The C runs from the far end of the wake cut along its lower side to the trailing edge, under the section to its
/// leading edge and over it back, then along the cut's upper side. Each grid line leaves the wall along the wall's normal (the
/// wake's lines lean as the trailing edge's normal) and turns, by the time it is a chord out, toward its far direction: the
/// section's normals mapped onto a half circle, the wake's lines fanning downstream. The angles never rise along the C, so no two
/// lines meet, and the cells at the wall are square to it.
struct FoamCGrid {
    /// The section from the lower trailing edge round the leading edge to the upper trailing edge, and the wall's outward normal
    /// there, degrees, falling from about 278 to about 82 with 180 at the leading edge.
    let surface: [SIMD2<Double>]
    let normals: [Double]
    /// Cells along the wake cut and out from the wall; m: the first cell's height on the wall and the far boundary's distance.
    let wake: Int
    let normal: Int
    let wall: Double
    let far: Double

    /// The points by their place along the C and their layer out from it.
    func points() -> [[SIMD2<Double>]] {
        let trailing = simd_length(surface[surface.count - 1] - surface[surface.count - 2])
        let alongWake = Self.growth(first: trailing, length: far, cells: wake)
        let out = Self.growth(first: wall, length: far, cells: normal)
        var cut = [0.0]
        for k in 0..<wake { cut.append(cut[k] + trailing * pow(alongWake, Double(k))) }
        let lowerWake = cut.reversed().dropLast().map { SIMD2(1 + $0, 0) }, upperWake = cut.dropFirst().map { SIMD2(1 + $0, 0) }
        let curve = lowerWake + surface + upperWake
        let (upperEdge, lowerEdge) = (normals[normals.count - 1], normals[0])
        // The far directions: the upper half's normals mapped onto 90..180°, the lower's onto 180..270°; the k-th wake line heads
        // for (k / wake)^1.5 of the far distance past its start.
        let mapped = normals.map { $0 <= 180 ? 90 + ($0 - upperEdge) / (180 - upperEdge) * 90 : 270 - (lowerEdge - $0) / (lowerEdge - 180) * 90 }
        let fan = (1...wake).map { atan2(1, pow(Double($0) / Double(wake), 1.5)) * 180 / .pi }
        let start = Array(repeating: lowerEdge, count: wake) + normals + Array(repeating: upperEdge, count: wake)
        let end = fan.reversed().map { 360 - $0 } + mapped + fan
        var grid = curve.map { [$0] }
        var reached = 0.0
        for j in 0..<normal {
            let step = wall * pow(out, Double(j))
            let turned = min(1, (reached + step / 2) / Self.turning), blend = turned * turned * (3 - 2 * turned)
            for i in grid.indices {
                let angle = (start[i] * (1 - blend) + end[i] * blend) * .pi / 180
                grid[i].append(grid[i][j] + step * SIMD2(cos(angle), sin(angle)))
            }
            reached += step
        }
        return grid
    }

    /// The polyMesh's files by their path in the case and their class: the wall is the patch `airfoil`, the far side and the
    /// cut's ends `farfield`, the two planes `frontAndBack`.
    func polyMesh() -> [(path: String, kind: String, body: String)] {
        let grid = points(), around = grid.count - 1, upper = wake + surface.count - 1
        // Points of the plane z = 0, the cut's upper side and the upper trailing edge being the lower's.
        var index: [Int: Int] = [:], plane: [SIMD2<Double>] = []
        func point(_ i: Int, _ j: Int) -> Int {
            let key = (j == 0 && i >= upper ? around - i : i) * (normal + 1) + j
            if let found = index[key] { return found }
            index[key] = plane.count
            plane.append(grid[key / (normal + 1)][j])
            return plane.count - 1
        }
        for j in 0...normal { for i in 0...around { _ = point(i, j) } }
        let depth = plane.count
        func cell(_ i: Int, _ j: Int) -> Int { j * around + i }
        // The face over the edge a → b and its copy at z = 1: its normal points to the right of a → b.
        func face(_ a: Int, _ b: Int) -> [Int] { [a, b, b + depth, a + depth] }
        var inner: [(owner: Int, neighbour: Int, face: [Int])] = []
        for j in 0..<normal {
            for i in 0..<around {
                if i + 1 < around { inner.append((cell(i, j), cell(i + 1, j), face(point(i + 1, j), point(i + 1, j + 1)))) }
                if j + 1 < normal { inner.append((cell(i, j), cell(i, j + 1), face(point(i + 1, j + 1), point(i, j + 1)))) }
            }
        }
        for i in 0..<wake { inner.append((cell(i, 0), cell(around - 1 - i, 0), face(point(i, 0), point(i + 1, 0)))) }
        inner.sort { ($0.owner, $0.neighbour) < ($1.owner, $1.neighbour) }
        let section = (wake..<upper).map { (cell($0, 0), face(point($0, 0), point($0 + 1, 0))) }
        let farSide = (0..<around).map { (cell($0, normal - 1), face(point($0 + 1, normal), point($0, normal))) }
            + (0..<normal).map { (cell(0, $0), face(point(0, $0 + 1), point(0, $0))) }
            + (0..<normal).map { (cell(around - 1, $0), face(point(around, $0), point(around, $0 + 1))) }
        var planes: [(Int, [Int])] = []
        for j in 0..<normal {
            for i in 0..<around {
                let corners = [point(i, j), point(i + 1, j), point(i + 1, j + 1), point(i, j + 1)]
                planes.append((cell(i, j), [corners[0], corners[3], corners[2], corners[1]]))
                planes.append((cell(i, j), corners.map { $0 + depth }))
            }
        }
        let boundary = section + farSide + planes
        let faces = inner.map(\.face) + boundary.map(\.1), owners = inner.map(\.owner) + boundary.map(\.0)
        func list(_ lines: [String]) -> String { "\(lines.count)\n(\n\(lines.joined(separator: "\n"))\n)" }
        let coordinates: [String] = [0.0, 1].flatMap { z in plane.map { "(\($0.x) \($0.y) \(z))" } }
        var start = inner.count
        let patches = [("airfoil", "wall", section.count), ("farfield", "patch", farSide.count), ("frontAndBack", "empty", planes.count)].map { name, kind, count in
            defer { start += count }
            return "\(name) { type \(kind); nFaces \(count); startFace \(start); }"
        }
        return [
            ("constant/polyMesh/points", "vectorField", list(coordinates)),
            ("constant/polyMesh/faces", "faceList", list(faces.map { "4(\($0.map(String.init).joined(separator: " ")))" })),
            ("constant/polyMesh/owner", "labelList", list(owners.map(String.init))),
            ("constant/polyMesh/neighbour", "labelList", list(inner.map { String($0.neighbour) })),
            ("constant/polyMesh/boundary", "polyBoundaryMesh", list(patches)),
        ]
    }

    /// The factor each cell is longer than the one before when `cells` cells, the first `first` long, fill `length`.
    static func growth(first: Double, length: Double, cells: Int) -> Double {
        var (low, high) = (1 + 1e-12, 4.0)
        for _ in 0..<200 {
            let factor = (low + high) / 2
            if first * (pow(factor, Double(cells)) - 1) / (factor - 1) > length { high = factor } else { low = factor }
        }
        return (low + high) / 2
    }

    /// m out from the wall by which a grid line has turned to its far direction.
    static let turning = 1.0
}

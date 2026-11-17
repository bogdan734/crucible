import Foundation
import Testing

@testable import CrucibleFlow

/// The C-grid round a section: OpenFOAM's polyMesh that is closed and in its order, no cell turned inside out, the cells at the
/// wall square to it, the cells along the wall and out from it filling their lengths.
@Suite struct FoamCGridTests {
    private static let grid: FoamCGrid = {
        let section = FoamAirfoil.section(thickness: 0.12, cells: 16)
        return FoamCGrid(surface: section.points, normals: section.normals, wake: 8, normal: 12, wall: 1e-4, far: 50)
    }()

    private static func numbers(_ body: String) -> [Int] {
        body.split(whereSeparator: { !$0.isNumber }).dropFirst().compactMap { Int($0) }
    }

    @Test func theMeshIsClosedAndInItsOrder() throws {
        let files = Dictionary(uniqueKeysWithValues: Self.grid.polyMesh().map { ($0.path, $0.body) })
        let owners = Self.numbers(try #require(files["constant/polyMesh/owner"]))
        let neighbours = Self.numbers(try #require(files["constant/polyMesh/neighbour"]))
        // 2 × 8 + 2 × 16 cells round the C, 12 out.
        let cells = (2 * 8 + 2 * 16) * 12
        #expect(Set(owners).count == cells && owners.max() == cells - 1)
        #expect(zip(owners, neighbours).allSatisfy { $0 < $1 })
        let pairs = zip(owners, neighbours).map { [$0, $1] }
        #expect(pairs == pairs.sorted { $0.lexicographicallyPrecedes($1) })
        // Every cell has its six faces.
        var faces = [Int](repeating: 0, count: cells)
        for cell in owners + neighbours { faces[cell] += 1 }
        #expect(faces.allSatisfy { $0 == 6 })
        // Each inner face looks from its owner to its neighbour: its normal, to the right of its first edge, points from the one's
        // centre to the other's.
        let coordinates = try #require(files["constant/polyMesh/points"]).split(separator: "\n").dropFirst(2).dropLast().map { line in
            line.dropFirst().dropLast().split(separator: " ").compactMap { Double($0) }
        }
        let corners = try #require(files["constant/polyMesh/faces"]).split(separator: "\n").dropFirst(2).dropLast().map { line in
            line.dropFirst(2).dropLast().split(separator: " ").compactMap { Int($0) }
        }
        // The points of two planes, the cut's upper side and the upper trailing edge being the lower's.
        #expect(coordinates.count == 2 * ((48 + 1) * (12 + 1) - (8 + 1)))
        var sums = [SIMD2<Double>](repeating: .zero, count: cells), counts = [Double](repeating: 0, count: cells)
        for (face, cell) in Array(zip(corners, owners)) + Array(zip(corners, neighbours)) {
            for point in face { sums[cell] += SIMD2(coordinates[point][0], coordinates[point][1]); counts[cell] += 1 }
        }
        for (face, pair) in zip(corners, zip(owners, neighbours)) {
            let (a, b) = (coordinates[face[0]], coordinates[face[1]])
            let across = sums[pair.1] / counts[pair.1] - sums[pair.0] / counts[pair.0]
            #expect((b[1] - a[1]) * across.x - (b[0] - a[0]) * across.y > 0, "face \(face)")
        }
        // Every cell is closed: its faces' area vectors, out of it, add up to nought.
        var closure = [SIMD3<Double>](repeating: .zero, count: cells), largest = [Double](repeating: 0, count: cells)
        for (index, face) in corners.enumerated() {
            let p = face.map { SIMD3(coordinates[$0][0], coordinates[$0][1], coordinates[$0][2]) }
            let (d1, d2) = (p[2] - p[0], p[3] - p[1])
            let area = 0.5 * SIMD3(d1.y * d2.z - d1.z * d2.y, d1.z * d2.x - d1.x * d2.z, d1.x * d2.y - d1.y * d2.x)
            let size = (area * area).sum().squareRoot()
            closure[owners[index]] += area
            largest[owners[index]] = max(largest[owners[index]], size)
            if index < neighbours.count {
                closure[neighbours[index]] -= area
                largest[neighbours[index]] = max(largest[neighbours[index]], size)
            }
        }
        #expect((0..<cells).allSatisfy { ((closure[$0] * closure[$0]).sum().squareRoot()) < 1e-9 * largest[$0] })
        let boundary = try #require(files["constant/polyMesh/boundary"])
        #expect(boundary.contains("airfoil { type wall; nFaces 32;") && boundary.contains("farfield { type patch; nFaces \(48 + 24);")
            && boundary.contains("frontAndBack { type empty; nFaces \(2 * cells);"))
    }

    @Test func noCellIsTurnedInsideOut() {
        let points = Self.grid.points()
        for i in 0..<(points.count - 1) {
            for j in 0..<(points[i].count - 1) {
                let corners = [points[i][j], points[i + 1][j], points[i + 1][j + 1], points[i][j + 1]]
                let area = (0..<4).map { corners[$0].x * corners[($0 + 1) % 4].y - corners[($0 + 1) % 4].x * corners[$0].y }.reduce(0, +)
                #expect(area > 0, "cell \(i), \(j)")
            }
        }
    }

    @Test func theLinesLeaveTheWallSquare() {
        let points = Self.grid.points(), normals = Self.grid.normals
        for (k, normal) in normals.enumerated() {
            let step = points[8 + k][1] - points[8 + k][0]
            #expect(abs(atan2(step.y, step.x) * 180 / .pi - (normal > 180 ? normal - 360 : normal)) < 0.01, "point \(k)")
        }
    }

    @Test func theLinesTurnToTheirFarDirections() {
        // Seen from where they start: the leading edge's line ends straight ahead, the upper trailing edge's straight up, the last
        // line of the upper wake 45° up downstream; each turned within a chord of 50.
        let points = Self.grid.points()
        func heading(_ i: Int) -> Double {
            let way = points[i][points[i].count - 1] - points[i][0]
            return atan2(way.y, way.x) * 180 / .pi
        }
        #expect(abs(heading(24) - 180) < 0.5 && abs(heading(40) - 90) < 1.5 && abs(heading(48) - 45) < 1.5, "\(heading(24)) \(heading(40)) \(heading(48))")
    }

    @Test func theCellsFillTheirLength() {
        let factor = FoamCGrid.growth(first: 2e-6, length: 500, cells: 128)
        #expect(abs(2e-6 * (pow(factor, 128) - 1) / (factor - 1) / 500 - 1) < 1e-9, "\(factor)")
        // The leading edge's line: its first cell is the wall's height.
        let line = Self.grid.points()[24], step = line[1] - line[0]
        #expect(line[0] == SIMD2(0, 0) && abs((step.x * step.x + step.y * step.y).squareRoot() - 1e-4) < 1e-12)
    }
}

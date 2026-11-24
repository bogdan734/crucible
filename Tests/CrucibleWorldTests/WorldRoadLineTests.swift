import Foundation
import Testing
import simd

@testable import CrucibleWorld

/// The line a driver takes down a closed road: the least bent path within reach of its middle.
@Suite struct WorldRoadLineTests {
    @Test func aRingIsTakenOnItsOuterEdge() throws {
        // A ring of 200 m radius with 3 m to go either way: the least bent path round it is the circle 3 m outside, bending 1 / 203
        // everywhere and 2π · 203 = 1275.5 m long; with no room to move the line is the road.
        let ring = RoadFixtures.loop(RoadFixtures.ring(radius: 200, corners: 720))
        let line = try ring.line(step: 5, reach: 3), middle = try ring.line(step: 5, reach: 0)
        let worst = line.curvatures.map { (bend: Double) -> Double in abs(bend * 203 - 1) }.max() ?? 1
        let (around, kept) = (line.lengths.reduce(0, +), middle.lengths.reduce(0, +))
        #expect(worst < 0.01 && abs(around / (2 * .pi * 203) - 1) < 0.002, "off by \(worst), \(around) m long")
        #expect(abs(kept / ring.length - 1) < 1e-3, "\(kept) m against \(ring.length)")
    }

    @Test func aZigzagIsGoneFromTheLineAndTheCornersAreCut() throws {
        // A stadium, straights of 400 m and bends of 50 m radius, drawn with a point every 5 m 0.8 m either side of the road in turn:
        // the zigzag bends the road's straights by 0.1 and more, the line's by less than 0.004 (a radius of 250 m) when it may go 3 m
        // either way; and the stadium without the zigzag has its bends eased: the squared curvatures sum to 0.0247 on the middle, 0.0208
        // on the line (the path 3 m outside, 0.0220, is not the least bent: it turns tighter where the straights end).
        let noisy = RoadFixtures.loop(RoadFixtures.stadium(straight: 400, radius: 50, spacing: 5, zigzag: 0.8))
        let raw = try noisy.line(step: 5, reach: 0).curvatures, line = try noisy.line(step: 5, reach: 3).curvatures
        #expect((raw[10..<70].max() ?? 0) > 0.05, "the zigzag bends the straight by \(raw[10..<70].max() ?? 0)")
        #expect((line[10..<70].max() ?? 1) < 0.004, "the line bends the straight by \(line[10..<70].max() ?? 1)")
        let clean = RoadFixtures.loop(RoadFixtures.stadium(straight: 400, radius: 50, spacing: 5))
        let (middle, cut) = (try clean.line(step: 5, reach: 0).curvatures.reduce(0) { $0 + $1 * $1 }, try clean.line(step: 5, reach: 3).curvatures.reduce(0) { $0 + $1 * $1 })
        #expect(abs(middle / 0.0247 - 1) < 0.01 && abs(cut / 0.0208 - 1) < 0.01, "the middle bends \(middle), the line \(cut)")
    }

    @Test func theLineIsTheLeastBentWithinTheRoad() {
        // The offsets from the road's middle stay within reach, and they are the minimum of the sum of the squared curvatures of the
        // circles through each point of the path and its neighbours, the points moved along the normals of the chords between their
        // neighbours: where an offset is free the sum is level (its slope, by differences, nil), where it is held at an edge the sum
        // would fall by going on.
        let middle = RoadFixtures.stadium(straight: 400, radius: 50, spacing: 5, zigzag: 0.8).map { SIMD2($0.east, $0.north) }
        let reach = 3.0, count = middle.count
        let offsets = LineOffsets.solve(middle: middle, reach: reach)
        let normal: [SIMD2<Double>] = (0..<count).map { index in
            let chord = middle[(index + 1) % count] - middle[(index + count - 1) % count]
            return SIMD2(-chord.y, chord.x) / simd_length(chord)
        }
        func bends(_ alphas: [Double]) -> Double {
            let path = (0..<count).map { middle[$0] + normal[$0] * alphas[$0] }
            return (0..<count).reduce(0) { total, index in
                let (before, at, after) = (path[(index + count - 1) % count], path[index], path[(index + 1) % count])
                let (arrival, departure) = (at - before, after - at)
                let bend = 2 * (arrival.x * departure.y - arrival.y * departure.x) / (simd_length(arrival) * simd_length(departure) * simd_length(after - before))
                return total + bend * bend
            }
        }
        #expect(offsets.count == count && offsets.allSatisfy { abs($0) <= reach + 1e-9 }, "\(offsets.map { abs($0) }.max() ?? 0) m")
        var worst = 0.0, held = 0
        for index in 0..<count {
            var (up, down) = (offsets, offsets)
            up[index] += 1e-4
            down[index] -= 1e-4
            let slope = (bends(up) - bends(down)) / 2e-4
            if offsets[index] >= reach - 1e-9 {
                held += 1
                worst = max(worst, slope)
            } else if offsets[index] <= -reach + 1e-9 {
                held += 1
                worst = max(worst, -slope)
            } else {
                worst = max(worst, abs(slope))
            }
        }
        #expect(worst < 1e-6 && held > 0, "the sum still falls by \(worst) a metre with \(held) offsets held")
    }

    @Test func aRingDrivenTheOtherWayBendsTheSame() throws {
        // Round the other way the bends are as sharp (the sign of a turn does not count) and the line as long.
        let corners = RoadFixtures.ring(radius: 200, corners: 720)
        let (left, right) = (RoadFixtures.loop(corners), RoadFixtures.loop(corners.reversed()))
        let (leftLine, rightLine) = (try left.line(step: 5, reach: 3), try right.line(step: 5, reach: 3))
        let worst = rightLine.curvatures.map { (bend: Double) -> Double in abs(bend * 203 - 1) }.max() ?? 1
        #expect(worst < 0.01 && abs(rightLine.lengths.reduce(0, +) / leftLine.lengths.reduce(0, +) - 1) < 1e-3, "off by \(worst)")
    }

    @Test func aLoopTooShortForALineIsRefused() {
        // A ring of 5 m radius is 31 m round: six points at 5 m, too few to say how it bends.
        let tiny = RoadFixtures.loop(RoadFixtures.ring(radius: 5, corners: 30))
        #expect(throws: WorldRoad.Problem.loop("a road of 6 points is too short to draw a line down")) { try tiny.line(step: 5, reach: 1) }
    }

    @Test func anOpenRoadHasNoLine() {
        // A line is drawn round a loop: where an open road begins and ends nothing says how the line leaves and joins.
        let open = RoadFixtures.road([(0, 0), (0, 100), (100, 100)])
        #expect(throws: WorldRoad.Problem.loop("a line is drawn down a closed road")) { try open.line(step: 5, reach: 3) }
    }
}

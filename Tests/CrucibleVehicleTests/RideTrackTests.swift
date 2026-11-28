import Foundation
import Testing
import simd

@testable import CrucibleVehicle

/// Tracks made from a seed: closed, never crossing or crowding themselves, no bend tighter than the car can take, the same for
/// the same seed.
@Suite struct RideTrackTests {
    @Test func aTrackClosesOnItselfAndTheSameSeedMakesTheSameOne() {
        // Its centreline comes back to where it began, 600 m to 1.5 km round for a radius of 150 m; the same seed, the same track;
        // another seed, another.
        let track = RideTrack(seed: 7)
        let (first, last) = (track.points[0], track.points[track.points.count - 1])
        #expect(simd_length(first - last) < 3 && track.length > 600 && track.length < 1500, "\(track.length)")
        #expect(RideTrack(seed: 7).points == track.points && RideTrack(seed: 8).points != track.points)
        let gaps = zip(track.points, track.points.dropFirst()).map { simd_length($1 - $0) }
        #expect(abs(gaps.reduce(0, +) + simd_length(first - last) - track.length) < 1e-6 && (gaps.max() ?? 9) < 3, "\(gaps.max() ?? 0)")
    }

    @Test func noTrackCrossesOrCrowdsItselfOrBendsTighterThanFifteenMetres() {
        // For forty seeds: every bend's radius, from three points a few metres apart, at least 15 m; any two points of the
        // centreline more than three widths apart along it at least two widths apart across, so the road's edges never touch; and
        // the track is no circle: its farthest point from the middle at least 1.2 times as far as its nearest.
        for seed in UInt64(1)...40 {
            let track = RideTrack(seed: seed), points = track.points, count = points.count
            var tightest = Double.infinity, nearest = Double.infinity
            for index in stride(from: 0, to: count, by: 2) {
                let (a, b, c) = (points[(index + count - 3) % count], points[index], points[(index + 3) % count])
                let area = abs((b - a).x * (c - a).y - (b - a).y * (c - a).x) / 2
                if area > 1e-9 { tightest = min(tightest, simd_length(b - a) * simd_length(c - b) * simd_length(c - a) / (4 * area)) }
            }
            let along = track.length / Double(count)
            for i in stride(from: 0, to: count, by: 4) {
                for j in stride(from: i + 4, to: count, by: 4) {
                    let apart = Double(j - i) * along
                    guard min(apart, track.length - apart) > 3 * track.width else { continue }
                    nearest = min(nearest, simd_length(points[i] - points[j]))
                }
            }
            let reach = points.map { simd_length($0) }
            #expect(tightest >= 15 && nearest >= 2 * track.width && (reach.max() ?? 0) > 1.2 * (reach.min() ?? 0), "seed \(seed): \(tightest) \(nearest)")
        }
    }

    @Test func aPointIsFoundAlongAndAcrossTheTrack() {
        // A point 2 m to the left of the centreline 100.5 m round, between two of its points, is 100.5 m along and 2 m across; one
        // to the right, −3 m; the start's heading points to the second point.
        let track = RideTrack(seed: 3), here = track.point(along: 100.5)
        let left = SIMD2(-sin(here.heading), cos(here.heading))
        let found = track.nearest(to: here.position + 2 * left), other = track.nearest(to: here.position - 3 * left)
        #expect(abs(found.along - 100.5) < 0.05 && abs(found.across - 2) < 0.01 && abs(other.across + 3) < 0.01, "\(found) \(other)")
        let start = track.point(along: 0), towards = track.points[1] - track.points[0]
        #expect(abs(remainder(start.heading - atan2(towards.y, towards.x), 2 * .pi)) < 1e-9 && start.position == track.points[0])
        #expect(abs(track.point(along: track.length + 100.5).position.x - here.position.x) < 1e-9)
    }
}

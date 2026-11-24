import CrucibleWorld
import Foundation
import Testing

@testable import CrucibleVehicle

/// A road as a track: its length cut into stretches, each with the bend and the climb it has there.
@Suite struct LapTrackTests {
    /// A closed ring of 200 m radius with 720 corners round 50.3° N, 6.9° E, drawn on a sphere of the Earth's mean radius.
    private func ring() -> WorldRoad {
        let (latitude, longitude, earth) = (50.3 * Double.pi / 180, 6.9 * Double.pi / 180, 6_371_000.0)
        var points = (0..<720).map { (index: Int) -> WorldRoad.Point in
            let angle = Double(index) * 2 * .pi / 720
            return WorldRoad.Point(latitude: latitude + 200 * sin(angle) / earth, longitude: longitude + 200 * cos(angle) / (earth * cos(latitude)))
        }
        points.append(points[0])
        return WorldRoad(name: nil, surface: .asphalt, points: points)
    }

    @Test func aRoadBecomesStretchesWithItsBendsAndClimbs() throws {
        // The ring with the ground rising and falling once round, 10 m each way: a stretch for each 5 m, together as long as the road, each
        // bending 1 / 200 within 2 % and climbing the central difference of the heights either side, at the height the ground has there.
        let road = ring(), count = Int(road.length / 5)
        let heights = (0..<count).map { 300 + 10 * sin(2 * Double.pi * Double($0) / Double(count)) }
        let track = try LapTrack(road: road, heights: heights, step: 5, window: 20)
        #expect(track.isClosed && track.lengths.count == count && track.altitudes == heights)
        #expect(abs(track.lengths.reduce(0, +) - road.length) < 1e-6)
        let worstBend = track.curvatures.map { (bend: Double) -> Double in abs(bend * 200 - 1) }.max() ?? 1
        #expect(worstBend < 0.02, "off by \(worstBend)")
        let steepest = 10 * sin(2 * Double.pi / Double(count)) / 5
        #expect(abs((track.gradients.max() ?? 0) / steepest - 1) < 1e-3 && abs((track.gradients.min() ?? 0) / -steepest - 1) < 1e-3)
        // The slope round the loop's end is the central difference too: the heights there are those of the neighbours across it.
        #expect(abs(track.gradients[0] - (heights[1] - heights[count - 1]) / 10) < 1e-12)
    }

    @Test func anOpenRoadsEndsClimbAsTheirOneSide() throws {
        // A kilometre due north with the ground rising 0.1 m a metre: every stretch climbs 0.1, the first and the last by the one side
        // they have.
        let degree = Double.pi / 180
        let road = WorldRoad(name: nil, surface: .asphalt, points: [.init(latitude: 50 * degree, longitude: 7 * degree), .init(latitude: 50.009 * degree, longitude: 7 * degree)])
        let count = Int(road.length / 5)
        let track = try LapTrack(road: road, heights: (0..<count).map { 100 + 0.5 * Double($0) }, step: 5, window: 20)
        #expect(!track.isClosed && track.gradients.allSatisfy { abs($0 - 0.1) < 1e-12 })
    }

    @Test func aTrackNeedsStretchesThatAddUp() {
        // Counts that differ, a stretch of no length, a bend below zero, a number that is not one, and a single stretch are no track;
        // nor are heights read with a step other than the road's.
        let flat = [0.0, 0.0]
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(lengths: [1, 1], curvatures: [0], gradients: flat, altitudes: flat, isClosed: false) }
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(lengths: [1, 0], curvatures: flat, gradients: flat, altitudes: flat, isClosed: false) }
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(lengths: [1, 1], curvatures: [0, -0.1], gradients: flat, altitudes: flat, isClosed: false) }
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(lengths: [1, 1], curvatures: flat, gradients: [0, .nan], altitudes: flat, isClosed: false) }
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(lengths: [1], curvatures: [0], gradients: [0], altitudes: [0], isClosed: false) }
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(lengths: [1, 1], curvatures: [0, .infinity], gradients: flat, altitudes: flat, isClosed: false) }
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(lengths: [1, 1], curvatures: flat, gradients: flat, altitudes: [0, .nan], isClosed: false) }
        #expect(throws: LapSimulation.Failure.self) { try LapTrack(road: ring(), heights: [1, 2, 3], step: 5, window: 20) }
    }
}

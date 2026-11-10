import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// An outline pushed along a path, built with FreeCAD. A solid with its outline on the path's centre has the volume of its area
/// times the length of the centre line, whatever the bends (Pappus), and the tests measure against that.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADSweepTests {
    private func sweep(_ path: [[CADValue]], profile: CADSketch = .circle(radius: 5), radius: CADValue? = nil) -> CADRecipe {
        CADRecipe(features: [.sweep("rail", sketch: profile, path: path, radius: radius)])
    }

    private func cubicMillimetres(_ result: CADResult) -> Double { result.volume * 1e9 }

    private func refused(_ recipe: CADRecipe, _ engine: CADEngine) async throws -> String {
        do {
            _ = try await engine.run(recipe)
        } catch let CADError.feature(_, step, message) {
            #expect(step == "rail")
            return message
        }
        Issue.record("the sweep was built")
        return ""
    }

    @Test func aCircleAlongAStraightPathIsACylinder() async throws {
        let engine = CADEngine()
        let result = try await engine.run(sweep([[0, 0, 0], [0, 0, 50]]))
        #expect(abs(cubicMillimetres(result) - Double.pi * 25 * 50) < 1e-3 && result.solids == 1 && result.faces == 3, "\(cubicMillimetres(result)) mm3")
        let step = try #require(result.steps.last)
        #expect(step.kind == "sweep" && step.base == nil)
        await engine.stop()
    }

    @Test func aCornerIsBentToTheRadiusAndTheVolumeIsTheAreaTimesTheCentreLine() async throws {
        let engine = CADEngine()
        // Up 50 mm, a quarter circle of radius 20 (the straight part stops 20 short of the corner), 50 mm along x: the centre line
        // is 30 + 31.416 + 30 mm long.
        let result = try await engine.run(sweep([[0, 0, 0], [0, 0, 50], [50, 0, 50]], radius: 20))
        let line = 30 + Double.pi / 2 * 20 + 30
        #expect(abs(cubicMillimetres(result) - Double.pi * 25 * line) < 1e-2 && result.solids == 1, "\(cubicMillimetres(result)) mm3")
        // The pipe spans the 50 mm of its path in x and z, with its 5 mm radius at the start and along its first run.
        let low = result.bounds.min * 1000, high = result.bounds.max * 1000
        #expect(abs(low.x + 5) < 1e-6 && abs(high.x - 50) < 1e-6 && abs(low.z) < 1e-6 && abs(high.z - 55) < 1e-6, "\(low) \(high)")
        await engine.stop()
    }

    @Test func severalBendsInSpaceAndTurnsOtherThanARightAngleAreMeasuredTheSame() async throws {
        let engine = CADEngine()
        let up = try await engine.run(sweep([[0, 0, 0], [0, 0, 40], [30, 0, 40], [30, 30, 40]], radius: 8))
        let long = (40 - 8) + Double.pi / 2 * 8 + (30 - 16) + Double.pi / 2 * 8 + (30 - 8)
        #expect(abs(cubicMillimetres(up) - Double.pi * 25 * long) < 1e-2, "two right-angle bends in three dimensions: \(cubicMillimetres(up)) mm3")
        // A turn of 45 degrees: the straight part stops r tan(22.5 deg) short of the corner, and the arc is r x 45 degrees long.
        let slant = try await engine.run(sweep([[0, 0, 0], [0, 0, 40], [30, 0, 70]], radius: 10))
        let tangent = 10 * tan(Double.pi / 8)
        let line = (40 - tangent) + 10 * Double.pi / 4 + (hypot(30, 30) - tangent)
        #expect(abs(cubicMillimetres(slant) - Double.pi * 25 * line) < 1e-2, "a turn of 45 degrees: \(cubicMillimetres(slant)) mm3")
        await engine.stop()
    }

    @Test func aPointOnTheLineOfItsNeighboursIsNoCorner() async throws {
        let engine = CADEngine()
        // The two slanted segments are one straight line, which floating point may bend by a hair: the only corner is the first.
        let result = try await engine.run(sweep([[0, 0, 0], [0, 0, 40], [10, 0, 50], [20, 0, 60]], radius: 5))
        let stop = 5 * tan(Double.pi / 8)
        let line = (40 - stop) + 5 * Double.pi / 4 + (hypot(20, 20) - stop)
        #expect(abs(cubicMillimetres(result) - Double.pi * 25 * line) < 1e-2, "\(cubicMillimetres(result)) mm3, want \(Double.pi * 25 * line)")
        await engine.stop()
    }

    @Test func aRingMakesAPipeAndARectangleAProfile() async throws {
        let engine = CADEngine()
        let path: [[CADValue]] = [[0, 0, 0], [0, 0, 50], [50, 0, 50]]
        let line = 30 + Double.pi / 2 * 20 + 30
        let ring = CADSketch(elements: [.circle(center: [0, 0], radius: 6), .circle(center: [0, 0], radius: 5)])
        let pipe = try await engine.run(sweep(path, profile: ring, radius: 20))
        #expect(abs(cubicMillimetres(pipe) - Double.pi * 11 * line) < 1e-2 && pipe.solids == 1, "\(cubicMillimetres(pipe)) mm3, \(pipe.solids) solids")
        let bar = try await engine.run(sweep(path, profile: .rectangle(width: 10, height: 4, at: [-5, -2]), radius: 20))
        #expect(abs(cubicMillimetres(bar) - 40 * line) < 1e-2, "\(cubicMillimetres(bar)) mm3")
        await engine.stop()
    }

    @Test func theProfileMayStandOnAnyPlaneAndThePathMayGoEitherWay() async throws {
        let engine = CADEngine()
        // Plane xz has its normal along -y; the path runs the other way, along +y, and then along -y from a plane at y = 10.
        let along = try await engine.run(sweep([[0, 0, 0], [0, 60, 0]], profile: .circle(radius: 5, plane: .xz)))
        #expect(abs(cubicMillimetres(along) - Double.pi * 25 * 60) < 1e-3, "\(cubicMillimetres(along)) mm3")
        let back = try await engine.run(sweep([[0, 10, 0], [0, -50, 0]], profile: .circle(radius: 5, plane: .xz, offset: -10)))
        #expect(abs(cubicMillimetres(back) - Double.pi * 25 * 60) < 1e-3, "\(cubicMillimetres(back)) mm3")
        await engine.stop()
    }

    @Test func aFormulaMayPlaceAPointAndSetTheBend() async throws {
        let engine = CADEngine()
        var recipe = sweep([[0, 0, 0], [0, 0, "h"], [50, 0, "h"]], radius: "r")
        recipe.parameters = ["h": 50, "r": 20]
        let result = try await engine.run(recipe)
        #expect(abs(cubicMillimetres(result) - Double.pi * 25 * (60 + Double.pi * 10)) < 1e-2, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func aProfileNotSquareToTheFirstSegmentOrNotAtItsFirstPointIsRefused() async throws {
        let engine = CADEngine()
        let slanted = try await refused(sweep([[0, 0, 0], [0, 40, 40]]), engine)
        #expect(slanted.contains("square to the first segment") && slanted.contains("plane xy"), "\(slanted)")
        let sideways = try await refused(sweep([[0, 0, 0], [40, 0, 0]]), engine)
        #expect(sideways.contains("square to the first segment"), "\(sideways)")
        let away = try await refused(sweep([[0, 0, 7], [0, 0, 50]]), engine)
        #expect(away.contains("through the first point of the path") && away.contains("offset 0"), "\(away)")
        await engine.stop()
    }

    @Test func aPathThatCannotBeFollowedIsRefusedWithItsPointNumber() async throws {
        let engine = CADEngine()
        let sharp = try await refused(sweep([[0, 0, 0], [0, 0, 50], [50, 0, 50]]), engine)
        #expect(sharp.contains("point 2") && sharp.contains("radius"), "a corner needs a bend radius: \(sharp)")
        let tight = try await refused(sweep([[0, 0, 0], [0, 0, 15], [50, 0, 15]], radius: 20), engine)
        #expect(tight.contains("point 2") && tight.contains("20") && tight.contains("15"), "the straight part is 15 mm and the bend needs 20: \(tight)")
        let crowded = try await refused(sweep([[0, 0, 0], [0, 0, 30], [30, 0, 30], [30, 0, 60]], radius: 20), engine)
        #expect(crowded.contains("points 2 and 3") && crowded.contains("40") && crowded.contains("30"), "two bends share the 30 mm between them, and need 40: \(crowded)")
        let twice = try await refused(sweep([[0, 0, 0], [0, 0, 0], [0, 0, 50]]), engine)
        #expect(twice.contains("point 2") && twice.contains("repeats"), "\(twice)")
        let closed = try await refused(sweep([[0, 0, 0], [0, 0, 50], [50, 0, 50], [0, 0, 0]], radius: 5), engine)
        #expect(closed.contains("close on itself"), "\(closed)")
        let single = try await refused(sweep([[0, 0, 0]]), engine)
        #expect(single.contains("at least two points"), "\(single)")
        await engine.stop()
    }
}

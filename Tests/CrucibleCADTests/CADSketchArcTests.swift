import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Arcs in a sketch, solved and pushed out by FreeCAD: a slot (two lines and two arcs joined end to end, tangent), and an arc
/// that runs counter-clockwise from its start to its end.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADSketchArcTests {
    private func cubic(_ volume: Double) -> Double { volume * 1e9 }

    /// A sector of the circle about the origin: the radius to where the arc starts, the arc, the radius back from where it ends.
    private func sector(from start: [CADValue], to end: [CADValue], radius: CADValue = 10) -> CADSketch {
        CADSketch(
            elements: [.line([0, 0], start), .arc(center: [0, 0], start: start, end: end), .line(end, [0, 0])],
            constraints: [
                .init(.coincident, .init(0, 2), .init(1, 1)), .init(.coincident, .init(1, 2), .init(2, 1)),
                .init(.coincident, .init(2, 2), .init(0, 1)), .init(.coincident, .init(0, 1), .init(-1, 1)),
                .init(.coincident, .init(1, 3), .init(-1, 1)), .init(.radius, .init(1), value: radius),
            ])
    }

    @Test func aSlotIsABarWithRoundEnds() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.pad("slot", sketch: .slot(length: 30, width: 10, at: [5, 2]), distance: 4)]))
        #expect(abs(cubic(result.volume) - ((30 - 10) * 10 + Double.pi * 25) * 4) < 1e-6, "\(cubic(result.volume)) mm3")
        let (low, high) = (result.bounds.min * 1000, result.bounds.max * 1000)
        #expect(abs(low.x - 5) < 1e-6 && abs(high.x - 35) < 1e-6 && abs(low.y - 2) < 1e-6 && abs(high.y - 12) < 1e-6, "\(low) \(high)")
        #expect(result.looseSketches.isEmpty, "the size and the place are all given")
        #expect(result.faces == 6, "two flat sides, two round ends, a top and a bottom")
        await engine.stop()
    }

    @Test func aSlotOfAnySizeComesFromTheSameShapeAndTakesFormulas() async throws {
        let engine = CADEngine()
        for (length, width) in [(100.0, 4.0), (6, 2), (200, 60), (10.5, 10)] {
            let slot = CADSketch.slot(length: .number(length), width: .number(width), at: [-3, 8])
            let result = try await engine.run(CADRecipe(features: [.pad("s", sketch: slot, distance: 1)]))
            let wanted = (length - width) * width + Double.pi * width * width / 4
            #expect(abs(cubic(result.volume) - wanted) < 1e-6, "\(length) x \(width): \(cubic(result.volume)) mm3, wanted \(wanted)")
        }
        let formulas = CADRecipe(
            parameters: ["w": 8, "l": "w * 4"], features: [.pad("s", sketch: .slot(length: "l", width: "w", at: ["w / 2", 0]), distance: 1)])
        let result = try await engine.run(formulas)
        #expect(abs(cubic(result.volume) - (24 * 8 + Double.pi * 16)) < 1e-6, "\(cubic(result.volume)) mm3")
        #expect(abs(result.bounds.min.x * 1000 - 4) < 1e-6 && abs(result.bounds.max.x * 1000 - 36) < 1e-6)
        await engine.stop()
    }

    @Test func aRoundedRectangleIsARectangleWithRoundCorners() async throws {
        let engine = CADEngine()
        let plate = CADSketch.roundedRectangle(width: 60, height: 40, radius: 6, at: [5, 3])
        let result = try await engine.run(CADRecipe(features: [.pad("plate", sketch: plate, distance: 5)]))
        #expect(abs(cubic(result.volume) - (60 * 40 - (4 - Double.pi) * 36) * 5) < 1e-6, "\(cubic(result.volume)) mm3")
        let (low, high) = (result.bounds.min * 1000, result.bounds.max * 1000)
        #expect(abs(low.x - 5) < 1e-6 && abs(high.x - 65) < 1e-6 && abs(low.y - 3) < 1e-6 && abs(high.y - 43) < 1e-6, "\(low) \(high)")
        #expect(result.looseSketches.isEmpty, "the size, the corner and the place are all given")
        #expect(result.faces == 10, "four flat sides, four round corners, a top and a bottom")
        await engine.stop()
    }

    @Test func aRoundedRectangleOfAnySizeComesFromTheSameShapeAndTakesFormulas() async throws {
        let engine = CADEngine()
        // From a bar almost as round-ended as a slot to a square almost as round as a circle.
        for (width, height, radius) in [(100.0, 6.0, 2.9), (10, 10, 4), (200, 120, 30), (30, 20, 0.5)] {
            let sketch = CADSketch.roundedRectangle(width: .number(width), height: .number(height), radius: .number(radius), at: [-3, 8])
            let result = try await engine.run(CADRecipe(features: [.pad("r", sketch: sketch, distance: 1)]))
            let wanted = width * height - (4 - Double.pi) * radius * radius
            #expect(abs(cubic(result.volume) - wanted) < 1e-6, "\(width) x \(height) round \(radius): \(cubic(result.volume)) mm3, wanted \(wanted)")
            #expect(result.looseSketches.isEmpty && result.faces == 10, "\(width) x \(height) round \(radius)")
        }
        let formulas = CADRecipe(
            parameters: ["w": 50, "r": "w / 10"],
            features: [.pad("r", sketch: .roundedRectangle(width: "w", height: "w / 2", radius: "r", at: ["r", 0]), distance: 1)])
        let result = try await engine.run(formulas)
        #expect(abs(cubic(result.volume) - (50 * 25 - (4 - Double.pi) * 25)) < 1e-6, "\(cubic(result.volume)) mm3")
        #expect(abs(result.bounds.min.x * 1000 - 5) < 1e-6 && abs(result.bounds.max.x * 1000 - 55) < 1e-6)
        await engine.stop()
    }

    @Test func anArcRunsCounterClockwiseFromItsStartToItsEnd() async throws {
        let engine = CADEngine()
        let quarter = try await engine.run(CADRecipe(features: [.pad("q", sketch: sector(from: [10, 0], to: [0, 10]), distance: 5)]))
        #expect(abs(cubic(quarter.volume) - Double.pi * 100 / 4 * 5) < 1e-6, "\(cubic(quarter.volume)) mm3")
        #expect(simd_distance(quarter.bounds.size * 1000, SIMD3(10, 10, 5)) < 1e-6, "\(quarter.bounds.size * 1000)")
        // From the start at the right to the end below it is three quarters, the long way round through the top and the left.
        let three = try await engine.run(CADRecipe(features: [.pad("t", sketch: sector(from: [10, 0], to: [0, -10]), distance: 5)]))
        #expect(abs(cubic(three.volume) - Double.pi * 100 * 3 / 4 * 5) < 1e-6, "\(cubic(three.volume)) mm3")
        #expect(simd_distance(three.bounds.size * 1000, SIMD3(20, 20, 5)) < 1e-6, "\(three.bounds.size * 1000)")
        await engine.stop()
    }

    @Test func anArcComesBackFromTheSolverAsAnArc() async throws {
        let engine = CADEngine()
        let solution = try await engine.solve(sector(from: [10, 0], to: [0, 10]))
        let arc = try #require(solution.elements.first { $0.kind == .arc })
        let points = arc.points.map { $0.map { value -> Double in
            guard case .number(let number) = value else { return .nan }
            return (number * 1e6).rounded() / 1e6
        } }
        #expect(points == [[0, 0], [10, 0], [0, 10]], "the centre, the start and the end")
        #expect(solution.closed && solution.solved)
        await engine.stop()
    }
}

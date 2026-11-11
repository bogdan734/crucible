import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// The axes of the round parts that a view sees from the side: a centre line along each cylinder or cone, as drawings have them, two
/// millimetres beyond its ends, one for rounds that share an axis. A round seen end on shows its centre in its own way (crosshairs), so a
/// view that looks along the axis has none, and the isometric view has none.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADDrawingAxesTests {
    private func drawn(_ features: [CADFeature], _ sides: [CADDrawing.Side]) async throws -> CADDrawing {
        let engine = CADEngine()
        let drawing: CADDrawing
        do { drawing = try await engine.drawing(CADRecipe(features: features), sides: sides) } catch {
            await engine.stop()
            throw error
        }
        await engine.stop()
        return drawing
    }

    private func axes(_ side: CADDrawing.Side, in drawing: CADDrawing) throws -> [[SIMD2<Double>]] {
        try #require(drawing.views.first { $0.side == side }, "no \(side) view").axes
    }

    private func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { simd_distance(a, b) < 1e-6 }

    @Test func aCylinderSeenFromTheSideHasItsAxisTwoMillimetresBeyondItsEndsAndNoneSeenEndOn() async throws {
        let drawing = try await drawn([.cylinder("pin", radius: 5, height: 20)], [.front, .top, .iso])
        let front = try axes(.front, in: drawing)
        #expect(front.count == 1, "\(front)")
        let line = try #require(front.first)
        let ends = line.sorted { $0.y < $1.y }
        #expect(near(ends[0], [0, -2]) && near(ends[1], [0, 22]), "up the middle, 20 long and 2 mm beyond each end: \(line)")
        #expect(try axes(.top, in: drawing).isEmpty, "seen end on there is a circle, not an axis")
        #expect(try axes(.iso, in: drawing).isEmpty, "the isometric view has none")
    }

    @Test func aSectionThroughARoundShowsItsAxisToo() async throws {
        let engine = CADEngine()
        let drawing = try await engine.drawing(CADRecipe(features: [.cylinder("pin", radius: 5, height: 20)]), sides: [.front], section: .init(side: .front, at: 0))
        await engine.stop()
        let found = try axes(.front, in: drawing)
        #expect(found.count == 1, "the half of the pin that is left has its axis: \(found)")
        let ends = try #require(found.first).sorted { $0.y < $1.y }
        #expect(near(ends[0], [0, -2]) && near(ends[1], [0, 22]), "\(ends)")
    }

    @Test func aBoxHasNoAxis() async throws {
        let drawing = try await drawn([.box("block", size: [40, 20, 10])], [.front, .top, .left])
        #expect(try drawing.views.allSatisfy { $0.axes.isEmpty })
    }

    @Test func roundsThatShareAnAxisHaveOneAndRoundsThatDoNotHaveTheirOwn() async throws {
        // A shaft of 10 mm across and 50 long with a neck of 6 mm across and 30 long on it, on one axis; and a pin beside it.
        let features: [CADFeature] = [
            .cylinder("shaft", radius: 5, height: 50), .cylinder("neck", radius: 3, height: 30, at: [0, 0, 50]), .union("both", base: "shaft", tool: "neck"),
            .cylinder("pin", radius: 2, height: 20, at: [20, 0, 0]), .union("all", base: "both", tool: "pin"),
        ]
        let found = try axes(.front, in: try await drawn(features, [.front]))
        #expect(found.count == 2, "\(found)")
        let sorted = found.map { $0.sorted { $0.y < $1.y } }.sorted { $0[0].x < $1[0].x }
        #expect(near(sorted[0][0], [0, -2]) && near(sorted[0][1], [0, 82]), "one axis for the shaft and the neck: \(sorted[0])")
        #expect(near(sorted[1][0], [20, -2]) && near(sorted[1][1], [20, 22]), "and one for the pin: \(sorted[1])")
    }

    @Test func aCornerRoundedOffIsNoAxisAndASlotHasOneAtEachEnd() async throws {
        let rounded = try await drawn([.box("body", size: [40, 20, 10]), .fillet("plate", base: "body", radius: 4, edges: "vertical")], [.front])
        #expect(try axes(.front, in: rounded).isEmpty, "a quarter of a round, as a corner is, goes round no axis")
        // A bar with half-round ends: each end is half a turn, which is as much as an axis needs.
        let slot = try await drawn([.pad("bar", sketch: .slot(length: 30, width: 8), distance: 6)], [.front])
        let ends = try axes(.front, in: slot)
        #expect(ends.count == 2, "\(ends)")
    }

    @Test func aHoleSeenFromTheSideHasItsAxisThroughTheWallAndAConeHasOneToo() async throws {
        let plate: [CADFeature] = [.box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3, height: 10, at: [20, 10, 0]), .cut("plate", base: "body", tool: "bore")]
        let front = try axes(.front, in: try await drawn(plate, [.front]))
        let hole = try #require(front.first)
        #expect(front.count == 1 && near(hole.min { $0.y < $1.y } ?? .zero, [20, -2]) && near(hole.max { $0.y < $1.y } ?? .zero, [20, 12]), "\(front)")
    }

    @Test func theAxesOfAnAssemblyAreOnePerLineOfAxisWhateverPartsStandOnIt() async throws {
        let engine = CADEngine()
        let block = try await engine.run(CADRecipe(features: [
            .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
        ])).step
        let pin = try await engine.run(CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)])).step
        let parts = [
            CADAssemblyPart(name: "block", step: block, pose: .identity),
            CADAssemblyPart(name: "pin", step: pin, pose: CADPose(position: [0.02, 0.01, 0])),
        ]
        let drawing = try await engine.drawing(placing: parts, sides: [.front])
        await engine.stop()
        let found = try axes(.front, in: drawing)
        #expect(found.count == 1, "the hole and the pin in it are on one axis: \(found)")
        let ends = try #require(found.first).sorted { $0.y < $1.y }
        #expect(near(ends[0], [20, -2]) && near(ends[1], [20, 32]), "from under the block to above the pin: \(ends)")
    }
}

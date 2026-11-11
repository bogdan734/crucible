import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A part seen from its sides, projected by FreeCAD's TechDraw: millimetres, x to the right and y up, as on paper.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADDrawingTests {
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

    private func view(_ side: CADDrawing.Side, in drawing: CADDrawing) throws -> CADDrawing.View {
        try #require(drawing.views.first { $0.side == side }, "no \(side) view")
    }

    private func lines(_ strokes: [CADDrawing.Stroke]) -> [[SIMD2<Double>]] {
        strokes.compactMap { if case .line(let points) = $0 { points } else { nil } }
    }

    private func circles(_ strokes: [CADDrawing.Stroke]) -> [(centre: SIMD2<Double>, radius: Double)] {
        strokes.compactMap { if case .circle(let centre, let radius) = $0 { (centre, radius) } else { nil } }
    }

    private func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ tolerance: Double = 1e-6) -> Bool { simd_distance(a, b) < tolerance }

    @Test func aHoleCutForAThreadIsGivenToTheSidesThatLookIntoItAtTheirCircle() async throws {
        let hole = { (id: String, x: Double, thread: String, fit: String?) in
            CADFeature(kind: .hole, id: id, at: [.number(x), 15, 10], base: id == "tapped" ? "plate" : "tapped", distance: -10, axis: "z", thread: thread, fit: fit)
        }
        let drawing = try await drawn(
            [.box("plate", size: [40, 30, 10]), hole("tapped", 10, "M6", nil), hole("clear", 30, "M6", "medium")], [.top, .bottom, .front])
        // Seen from above the drill of M6 is a circle of 5 mm across at the mouth of the hole; the clearance hole is not a thread.
        let top = try view(.top, in: drawing)
        #expect(top.threads == [.init(centre: [10, 15], radius: 2.5, thread: "M6")], "\(top.threads)")
        #expect(circles(top.visible).contains { near($0.centre, [10, 15]) && abs($0.radius - 2.5) < 1e-6 }, "and the circle is there to be found")
        // From below x runs the same way and y the other: the hole is at y -15 on the sheet.
        #expect(try view(.bottom, in: drawing).threads == [.init(centre: [10, -15], radius: 2.5, thread: "M6")])
        #expect(try view(.front, in: drawing).threads.isEmpty, "seen from the side a hole is no circle")
    }

    @Test func eachSideOfABlockIsTheBoxOfThatSideWithXRightAndYUp() async throws {
        // The block spans x 10…50, y 2…22 and z 5…15. Seen from the left the front of the part is on the right, so x is -y there.
        let drawing = try await drawn(
            [.box("block", size: [40, 20, 10], at: [10, 2, 5])], [.front, .back, .top, .bottom, .left, .right])
        let boxes: [CADDrawing.Side: (low: SIMD2<Double>, high: SIMD2<Double>)] = [
            .front: ([10, 5], [50, 15]), .back: ([-50, 5], [-10, 15]), .top: ([10, 2], [50, 22]),
            .bottom: ([10, -22], [50, -2]), .left: ([-22, 5], [-2, 15]), .right: ([2, 5], [22, 15]),
        ]
        #expect(drawing.views.map(\.side) == [.front, .back, .top, .bottom, .left, .right])
        for side in boxes.keys {
            let seen = try view(side, in: drawing)
            let box = try #require(boxes[side])
            #expect(near(seen.bounds.low, box.low) && near(seen.bounds.high, box.high), "\(side): \(seen.bounds)")
            #expect(seen.visible.count == 4 && seen.smooth.isEmpty && seen.hidden.isEmpty, "\(side): the four edges of a rectangle")
        }
    }

    @Test func aThroughHoleIsACircleFromAboveAndTwoHiddenEdgesFromTheSide() async throws {
        let drawing = try await drawn(
            [
                .box("plate", size: [40, 20, 10]), .cylinder("pin", radius: 3, height: 10, at: [20, 10, 0]),
                .cut("holed", base: "plate", tool: "pin"),
            ], [.top, .front])
        let top = try view(.top, in: drawing)
        let ring = try #require(circles(top.visible).first)
        #expect(circles(top.visible).count == 1 && near(ring.centre, [20, 10]) && abs(ring.radius - 3) < 1e-9, "\(top.visible)")
        #expect(lines(top.visible).count == 4)
        #expect(top.hidden.isEmpty, "the far end of the hole lies behind its near end, on the same circle")
        // From the front the walls of the hole are behind the face: two dashed lines. Its ends are edge-on and lie on the outline.
        let front = try view(.front, in: drawing)
        let walls = lines(front.hidden).map { $0.sorted { $0.x < $1.x || ($0.x == $1.x && $0.y < $1.y) } }.sorted { $0[0].x < $1[0].x }
        #expect(walls.count == 2 && front.hidden.count == 2, "\(front.hidden)")
        #expect(
            walls.count == 2 && near(walls[0][0], [17, 0]) && near(walls[0][1], [17, 10]) && near(walls[1][0], [23, 0])
                && near(walls[1][1], [23, 10]), "\(walls)")
    }

    @Test func aCylinderSeenFromTheSideHasItsSilhouetteAndNoSeam() async throws {
        let drawing = try await drawn([.cylinder("can", radius: 10, height: 30)], [.front, .top])
        let front = try view(.front, in: drawing)
        #expect(near(front.bounds.low, [-10, 0]) && near(front.bounds.high, [10, 30]), "\(front.bounds)")
        // The two flat ends seen edge-on and the two sides, each a straight line: no point of a line lies off it.
        #expect(lines(front.visible).count == 4 && front.visible.count == 4, "\(front.visible)")
        #expect(lines(front.visible).allSatisfy { $0.count == 2 }, "a straight line is its two ends")
        let top = try view(.top, in: drawing)
        let ring = try #require(circles(top.visible).first)
        #expect(top.visible.count == 1 && near(ring.centre, [0, 0]) && abs(ring.radius - 10) < 1e-9, "\(top.visible)")
    }

    @Test func theIsometricViewOfACubeIsAsWideAndTallAsItsProjectionIs() async throws {
        let drawing = try await drawn([.box("cube", size: [10, 10, 10])], [.iso])
        let iso = try view(.iso, in: drawing)
        // Looking along (-1, 1, -1): the width is 20 / sqrt 2, the height 40 / sqrt 6; nine edges are seen and three are behind.
        #expect(abs(iso.bounds.size.x - 20 / 2.0.squareRoot()) < 1e-3 && abs(iso.bounds.size.y - 40 / 6.0.squareRoot()) < 1e-3, "\(iso.bounds)")
        #expect(iso.visible.count == 9 && iso.hidden.count == 3, "\(iso.visible.count) seen, \(iso.hidden.count) behind")
    }

    @Test func theLineWhereARoundMeetsAFlatFaceIsSmooth() async throws {
        let drawing = try await drawn(
            [.box("block", size: [40, 20, 10]), .fillet("round", base: "block", radius: 3, edges: "vertical")], [.front])
        let front = try view(.front, in: drawing)
        // The round at each upright corner begins 3 mm in from the side: a line there, but not a sharp edge.
        let upright = lines(front.smooth).filter { $0.count == 2 && abs($0[0].x - $0[1].x) < 1e-9 }.map { $0[0].x }.sorted()
        #expect(upright.contains { abs($0 - 3) < 1e-6 } && upright.contains { abs($0 - 37) < 1e-6 }, "\(front.smooth)")
        #expect(abs(front.bounds.size.x - 40) < 1e-6 && abs(front.bounds.size.y - 10) < 1e-6, "\(front.bounds)")
    }
}

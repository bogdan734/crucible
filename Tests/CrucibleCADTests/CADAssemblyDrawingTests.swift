import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// The lines of an assembly seen from each side, with the parts where they stand; the suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADAssemblyDrawingTests {
    private let engine = CADEngine()

    /// A block 40 x 20 x 10 mm with a 6.4 mm hole through it at (20, 10), and a pin of 6 mm and 30 long.
    private static let block = CADRecipe(features: [
        .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
    ])
    private static let pin = CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)])

    private func part(_ name: String, _ recipe: CADRecipe, at position: SIMD3<Double> = .zero) async throws -> CADAssemblyPart {
        CADAssemblyPart(name: name, step: try await engine.run(recipe).step, pose: CADPose(position: position))
    }

    private func radii(_ strokes: [CADDrawing.Stroke]) -> [Double] {
        strokes.compactMap { stroke in
            if case .circle(_, let radius) = stroke { radius } else { nil }
        }.sorted()
    }

    @Test func thePartsAreDrawnWhereTheyStandAndTheViewsAreOfAllOfThem() async throws {
        // The pin stands in the hole, 20 mm of it above the block: 40 wide and 30 tall from the front, and from above the pin's end
        // (radius 3) and the mouth of the hole round it (radius 3.2).
        let block = try await part("block", Self.block)
        let pin = try await part("pin", Self.pin, at: [0.02, 0.01, 0])
        let drawing = try await engine.drawing(placing: [block, pin], sides: [.front, .top])
        let front = try #require(drawing.views.first { $0.side == .front })
        let top = try #require(drawing.views.first { $0.side == .top })
        #expect(abs(front.bounds.size.x - 40) < 1e-6 && abs(front.bounds.size.y - 30) < 1e-6, "\(front.bounds)")
        let rounds = radii(top.visible)
        #expect(rounds.contains { abs($0 - 3) < 1e-6 } && rounds.contains { abs($0 - 3.2) < 1e-6 }, "\(rounds)")
        await engine.stop()
    }

    @Test func aPartThatIsMovedIsDrawnWhereItWasMoved() async throws {
        // The same pin 30 mm to the right of where it stood, at x = 50: the front view reaches from the block's side at 0 to the pin's far
        // side at 53.
        let block = try await part("block", Self.block)
        let pin = try await part("pin", Self.pin, at: [0.05, 0.01, 0])
        let drawing = try await engine.drawing(placing: [block, pin], sides: [.front])
        let front = try #require(drawing.views.first)
        #expect(abs(front.bounds.size.x - 53) < 1e-6, "\(front.bounds)")
        await engine.stop()
    }

    @Test func twoPartsThatTouchKeepTheLineWhereTheyMeet() async throws {
        // Two plates 40 x 20 x 10 mm laid one on the other. From the front the join, 10 mm up, is an edge of both parts: a line
        // that merging the plates into one solid would lose.
        let plate = CADRecipe(features: [.box("plate", size: [40, 20, 10])])
        let drawing = try await engine.drawing(
            placing: [try await part("lower", plate), try await part("upper", plate, at: [0, 0, 0.01])], sides: [.front])
        let front = try #require(drawing.views.first)
        #expect(abs(front.bounds.size.x - 40) < 1e-6 && abs(front.bounds.size.y - 20) < 1e-6, "\(front.bounds)")
        let joins = front.visible.filter { stroke in
            guard case .line(let points) = stroke, points.count == 2 else { return false }
            let ends = points.sorted { $0.x < $1.x }
            return abs(ends[0].x) < 1e-6 && abs(ends[0].y - 10) < 1e-6 && abs(ends[1].x - 40) < 1e-6 && abs(ends[1].y - 10) < 1e-6
        }
        #expect(joins.count == 1, "the join is drawn once: \(front.visible)")
        await engine.stop()
    }

    /// How far `point` is from the nearest of `strokes`.
    private func gap(_ point: SIMD2<Double>, to strokes: [CADDrawing.Stroke]) -> Double {
        func distance(_ from: SIMD2<Double>, _ to: SIMD2<Double>) -> Double {
            let along = to - from, square = simd_dot(along, along)
            let foot = square > 0 ? min(max(simd_dot(point - from, along) / square, 0), 1) : 0
            return simd_distance(point, from + along * foot)
        }
        return strokes.map { stroke -> Double in
            switch stroke {
            case .circle(let centre, let radius): abs(simd_distance(point, centre) - radius)
            case .line(let points): zip(points, points.dropFirst()).map(distance).min() ?? .infinity
            }
        }.min() ?? .infinity
    }

    @Test func eachPartThatShowsInTheIsometricViewHasPointsOnItsSeenEdges() async throws {
        // The pin stands in the hole of the block; a cube of 4 mm lies inside the block's material, where nothing shows it.
        let block = try await part("block", Self.block)
        let pin = try await part("pin", Self.pin, at: [0.02, 0.01, 0])
        let cube = try await part("cube", CADRecipe(features: [.box("cube", size: [4, 4, 4])]), at: [0.005, 0.005, 0.003])
        let drawing = try await engine.drawing(placing: [block, pin, cube], sides: [.front, .iso])
        let iso = try #require(drawing.views.first { $0.side == .iso })
        #expect(try #require(drawing.views.first { $0.side == .front }).anchors.isEmpty, "only the isometric view has balloons")
        #expect(iso.anchors.map(\.item) == [1, 2], "the parts in the order they were given, from 1; the cube is not seen: \(iso.anchors.map(\.item))")
        let alone = try await engine.drawing(placing: [pin], sides: [.iso])
        let pinAlone = try #require(alone.views.first).visible
        for anchor in iso.anchors {
            #expect(!anchor.points.isEmpty, "part \(anchor.item) has no point")
            for point in anchor.points { #expect(gap(point, to: iso.visible) < 0.05, "part \(anchor.item): \(point) is not on a seen edge") }
        }
        // The longest edges come first: the block's first point is on one of its four edges 40 mm long, 40 × √(2/3) mm on paper.
        let blockFirst = try #require(iso.anchors.first { $0.item == 1 }?.points.first)
        let longest = iso.visible.filter { stroke in
            if case .line(let points) = stroke, points.count == 2 { abs(simd_distance(points[0], points[1]) - 40 * (2.0 / 3).squareRoot()) < 1e-3 } else { false }
        }
        #expect(!longest.isEmpty && gap(blockFirst, to: longest) < 0.05, "\(blockFirst) is not on a long edge of the block")
        let pinPoints = try #require(iso.anchors.first { $0.item == 2 }).points
        for point in pinPoints { #expect(gap(point, to: pinAlone) < 0.05, "\(point) is not on an edge of the pin") }
        await engine.stop()
    }

    @Test func aPartWithNoSeenEdgeIsPointedAtOnItsSurface() async throws {
        // The pin stands in the hole of the block with a bar across its top, which hides its end: its sides show, and no edge of it
        // does (the outline of a cylinder is not an edge of it). Its balloon points at its surface.
        let bar = CADRecipe(features: [.box("bar", size: [30, 10, 4])])
        let pin = try await part("pin", CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)]), at: [0.02, 0.01, 0])
        let placed = [try await part("block", Self.block), pin, try await part("bar", bar, at: [0.005, 0.005, 0.03])]
        let drawing = try await engine.drawing(placing: placed, sides: [.iso])
        let iso = try #require(drawing.views.first)
        let points = try #require(iso.anchors.first { $0.item == 2 }, "the pin shows its sides: \(iso.anchors.map(\.item))").points
        // The pin on its own, where it stands, shows all of itself: the points are in its outline, the furthest from the lines of the
        // view first, and the first stands clear of them.
        let alone = try #require(try await engine.drawing(placing: [pin], sides: [.iso]).views.first).bounds
        for point in points {
            #expect(point.x > alone.low.x && point.x < alone.high.x && point.y > alone.low.y && point.y < alone.high.y, "\(point) is off the pin: \(alone)")
        }
        let gaps = points.map { gap($0, to: iso.visible) }
        #expect(gaps == gaps.sorted(by: >) && gaps[0] > 1, "the furthest from the lines first: \(gaps)")
        await engine.stop()
    }

    @Test func aSectionCutsAllTheParts() async throws {
        let block = try await part("block", Self.block)
        let pin = try await part("pin", Self.pin, at: [0.02, 0.01, 0])
        let drawing = try await engine.drawing(placing: [block, pin], sides: [.front, .top], section: .init(side: .front, at: 10))
        let front = try #require(drawing.views.first { $0.side == .front })
        let cut = try #require(front.cut)
        // Along y = 10 the plane meets the block twice (either side of the hole) and the pin once.
        #expect(cut.loops.count == 3, "\(cut.loops.count) outlines")
        await engine.stop()
    }
}

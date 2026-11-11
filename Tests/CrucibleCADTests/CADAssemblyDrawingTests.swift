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

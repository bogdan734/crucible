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

    /// A plate 60 x 40 x 10 mm with a 9 mm hole through it at (30, 20) and an M8 bolt 30 mm long hanging from its head on the plate,
    /// in the hole: the bolt's axis is the line x = 30, y = 20; its head stands from z = 10 to 15.3.
    private func bolted(fastener: Bool) async throws -> [CADAssemblyPart] {
        let plate = CADRecipe(features: [
            .box("body", size: [60, 40, 10]), .cylinder("bore", radius: 4.5, height: 10, at: [30, 20, 0]), .cut("plate", base: "body", tool: "bore"),
        ])
        let bolt = CADAssemblyPart(
            name: "bolt", step: try await engine.run(CADRecipe(features: [.bolt("bolt", thread: "M8", length: 30)])).step,
            pose: CADPose(position: [0.03, 0.02, 0.01]), fastener: fastener)
        return [try await part("plate", plate), bolt]
    }

    /// The vertical lines of a view at x, as the stretch of y each covers.
    private func uprights(_ view: CADDrawing.View, at x: Double) -> [ClosedRange<Double>] {
        view.visible.compactMap { stroke in
            guard case .line(let points) = stroke, points.count == 2, abs(points[0].x - x) < 0.01, abs(points[1].x - x) < 0.01 else { return nil }
            return min(points[0].y, points[1].y)...max(points[0].y, points[1].y)
        }
    }

    @Test func aFastenerThatTheSectionCutsAlongItsAxisIsLeftWholeAndIsNotAnOutlineToHatch() async throws {
        let drawing = try await engine.drawing(placing: try await bolted(fastener: true), sides: [.front], section: .init(side: .front, at: 20))
        let front = try #require(drawing.views.first)
        let cut = try #require(front.cut)
        #expect(cut.owners == [0, 0], "the plate's two strips, and nothing of the bolt: \(cut.owners)")
        // Whole, the head shows the edges between its faces. Cut, it would show the flat cut face, with none of them: a hexagon of
        // 13 mm across the flats has its corners 7.506 and 3.753 from the axis, as seen with a corner along x.
        let edge = uprights(front, at: 30 - 13 / 3.0.squareRoot() / 2)
        #expect(edge.contains { abs($0.lowerBound - 10) < 1e-3 && abs($0.upperBound - 15.3) < 1e-3 }, "an edge of the head, 10 to 15.3 up: \(edge)")
        // The plate is cut, and its hole shows where the cut face ends: a wall at 4.5 mm either side of the bolt, as high as the plate.
        let wall = uprights(front, at: 25.5)
        #expect(wall.contains { abs($0.lowerBound) < 1e-3 && abs($0.upperBound - 10) < 1e-3 }, "the wall of the hole, 0 to 10 up: \(wall)")
        await engine.stop()
    }

    @Test func aPlaneThatPassesMoreThanAHalfMillimetreFromTheAxisCutsTheFastenerAfterAll() async throws {
        let parts = try await bolted(fastener: true)
        let near = try await engine.drawing(placing: parts, sides: [.front], section: .init(side: .front, at: 20.3))
        #expect(try #require(near.views.first?.cut).owners == [0, 0], "0.3 mm off the axis still runs along it")
        let off = try await engine.drawing(placing: parts, sides: [.front], section: .init(side: .front, at: 21))
        #expect(try #require(off.views.first?.cut).owners.sorted() == [0, 0, 1], "1 mm off the axis it cuts a strip of the shank")
        await engine.stop()
    }

    @Test func aFastenerThatTheSectionCutsAcrossItsAxisIsCutAsAnyPartIs() async throws {
        // From above the plane z = 1 meets the plate (its outline and the hole) and the shank of the bolt, a circle. It passes through
        // the bolt's centre of mass, 1 mm up (head 776 mm³ at 12.65, shank 1508 mm³ at -5), but across its axis, not along it.
        let drawing = try await engine.drawing(placing: try await bolted(fastener: true), sides: [.top], section: .init(side: .top, at: 1))
        let cut = try #require(drawing.views.first?.cut)
        #expect(cut.owners.sorted() == [0, 0, 1], "\(cut.owners)")
        await engine.stop()
    }

    @Test func aFastenerThatLiesOnItsSideIsJudgedByThePoseItStandsIn() async throws {
        // The bolt turned a quarter about x lies along y, its axis the line x = 30, z = 10, and its centre of mass 9 mm along it from
        // the head's bearing face, at y = 29. A plane across z at 10 runs along that axis; a plane across y at 29 cuts across it.
        func lying(fastener: Bool) async throws -> [CADAssemblyPart] {
            let step = try await engine.run(CADRecipe(features: [.bolt("bolt", thread: "M8", length: 30)])).step
            return [CADAssemblyPart(name: "bolt", step: step, pose: CADPose(position: [0.03, 0.02, 0.01], rotation: [.pi / 2, 0, 0]), fastener: fastener)]
        }
        let whole = try await engine.drawing(placing: try await lying(fastener: true), sides: [.top], section: .init(side: .top, at: 10))
        #expect(try #require(whole.views.first?.cut).loops.isEmpty, "along its axis, so it is left whole")
        let cut = try await engine.drawing(placing: try await lying(fastener: false), sides: [.top], section: .init(side: .top, at: 10))
        #expect(!(try #require(cut.views.first?.cut).loops.isEmpty), "the same plane cuts a bolt that is not marked")
        let across = try await engine.drawing(placing: try await lying(fastener: true), sides: [.front], section: .init(side: .front, at: 29))
        #expect(!(try #require(across.views.first?.cut).loops.isEmpty), "across its axis a fastener is cut")
        await engine.stop()
    }

    @Test func aPartThatIsNotMarkedAFastenerIsCutWhateverItIs() async throws {
        let drawing = try await engine.drawing(placing: try await bolted(fastener: false), sides: [.front], section: .init(side: .front, at: 20))
        let front = try #require(drawing.views.first)
        #expect(try #require(front.cut).owners.sorted() == [0, 0, 1], "the bolt is cut, so its outline is one of the loops")
        #expect(uprights(front, at: 30 - 13 / 3.0.squareRoot() / 2).isEmpty, "and its head is a flat face with no edges")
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
        #expect(cut.owners.sorted() == [0, 0, 1], "the block's two and the pin's one: \(cut.owners)")
        let pinLoop = cut.loops[try #require(cut.owners.firstIndex(of: 1))]
        let xs = pinLoop.map(\.x), ys = pinLoop.map(\.y)
        #expect(abs(xs.min()! - 17) < 1e-6 && abs(xs.max()! - 23) < 1e-6 && abs(ys.max()! - 30) < 1e-6, "the outline of the pin, 6 wide and 30 tall: \(pinLoop)")
        await engine.stop()
    }

    /// A block 40 x 20 x 10 mm with a closed cavity inside it, 10 x 6 x 4 mm (x 15 to 25, y 7 to 13, z 3 to 7), and a cube 4 x 4 x 2 mm
    /// that lies in the cavity (x 18 to 22, y 8 to 12, z 4 to 6) once it is put at (18, 8, 4): no view from outside shows it.
    private static let hollow = CADRecipe(features: [
        .box("body", size: [40, 20, 10]), .box("void", size: [10, 6, 4], at: [15, 7, 3]), .cut("hollow", base: "body", tool: "void"),
    ])
    private static let cube = CADRecipe(features: [.box("cube", size: [4, 4, 2])])

    @Test func aPartTheIsometricViewHidesIsNumberedOnTheSectionThatOpensTheCavityItLiesIn() async throws {
        // The plane across y at 10 takes the front wall and the front half of the cube away and shows the cube cut, with the room
        // round it. The isometric view numbers the block, so the section numbers only what that does not.
        let placed = [try await part("block", Self.hollow), try await part("cube", Self.cube, at: [0.018, 0.008, 0.004])]
        let drawing = try await engine.drawing(placing: placed, sides: [.front, .iso], section: .init(side: .front, at: 10))
        let iso = try #require(drawing.views.first { $0.side == .iso })
        let front = try #require(drawing.views.first { $0.side == .front })
        #expect(iso.anchors.map(\.item) == [1], "the cube is not seen from outside: \(iso.anchors.map(\.item))")
        #expect(front.anchors.map(\.item) == [2], "the section numbers the cube and nothing the isometric view numbers: \(front.anchors.map(\.item))")
        let points = try #require(front.anchors.first).points
        #expect(!points.isEmpty)
        for point in points {
            #expect(point.x > 18 - 0.05 && point.x < 22 + 0.05 && point.y > 4 - 0.05 && point.y < 6 + 0.05, "\(point) is not on the cube, cut at x 18 to 22, z 4 to 6")
            #expect(gap(point, to: front.visible) < 0.05, "\(point) is not on a line of the section")
        }
        await engine.stop()
    }

    @Test func withoutAnIsometricViewTheSectionNumbersEveryPartItShows() async throws {
        let placed = [try await part("block", Self.hollow), try await part("cube", Self.cube, at: [0.018, 0.008, 0.004])]
        let drawing = try await engine.drawing(placing: placed, sides: [.front], section: .init(side: .front, at: 10))
        #expect(try #require(drawing.views.first).anchors.map(\.item) == [1, 2])
        await engine.stop()
    }

    @Test func aScrewLeftWholeInTheSectionIsNumberedThereWhenNothingElseShowsIt() async throws {
        // A cavity 40 x 20 x 46 mm in a block 60 x 40 x 50 holds an M8 bolt 30 long, standing from z = 5 to its head at 40.3 on the
        // axis x = 30, y = 20. The plane across y at 20 runs along the axis, so the bolt is left whole, with no outline to hatch.
        let chamber = CADRecipe(features: [
            .box("body", size: [60, 40, 50]), .box("void", size: [40, 20, 46], at: [10, 10, 2]), .cut("chamber", base: "body", tool: "void"),
        ])
        let step = try await engine.run(CADRecipe(features: [.bolt("bolt", thread: "M8", length: 30)])).step
        let bolt = CADAssemblyPart(name: "bolt", step: step, pose: CADPose(position: [0.03, 0.02, 0.035]), fastener: true)
        let drawing = try await engine.drawing(
            placing: [try await part("chamber", chamber), bolt], sides: [.front, .iso], section: .init(side: .front, at: 20))
        let front = try #require(drawing.views.first { $0.side == .front })
        #expect(!(try #require(front.cut)).owners.contains(1), "the bolt is whole")
        #expect(front.anchors.map(\.item) == [2], "\(front.anchors.map(\.item))")
        let points = try #require(front.anchors.first).points
        for point in points {
            #expect(point.x > 30 - 7.6 && point.x < 30 + 7.6 && point.y > 5 - 0.05 && point.y < 40.3 + 0.05, "\(point) is off the bolt")
        }
        // Whole, the head has its near flat, whose edges stand over the axis, at x = 30; cut in half, the bolt would have none of them.
        #expect(points.contains { abs($0.x - 30) < 1e-3 }, "no point on the edges of the near side of the head: \(points)")
        await engine.stop()
    }
}

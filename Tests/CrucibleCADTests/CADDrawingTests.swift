import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A part seen from its sides, projected by FreeCAD's TechDraw: millimetres, x to the right and y up, as on paper.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADDrawingTests {
    private func drawn(_ features: [CADFeature], _ sides: [CADDrawing.Side], section: CADDrawing.Section? = nil) async throws -> CADDrawing {
        let engine = CADEngine()
        let drawing: CADDrawing
        do { drawing = try await engine.drawing(CADRecipe(features: features), sides: sides, section: section) } catch {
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

    /// The area a closed polyline encloses, by the shoelace rule.
    private func area(_ loop: [SIMD2<Double>]) -> Double {
        abs(loop.indices.reduce(0) { sum, index in sum + loop[index].x * loop[(index + 1) % loop.count].y - loop[(index + 1) % loop.count].x * loop[index].y }) / 2
    }

    private func refusal(_ features: [CADFeature], _ sides: [CADDrawing.Side], _ section: CADDrawing.Section) async -> String? {
        do { _ = try await drawn(features, sides, section: section) } catch let CADError.failed(message) { return message } catch { return "\(error)" }
        return nil
    }

    @Test func aDrawingKnowsTheVolumeOfThePartInCubicMillimetres() async throws {
        // 40 × 20 × 10 mm less a bore of 3.2 mm radius through the 10 mm: the volume of the solid, not of anything the lines are made from.
        let part: [CADFeature] = [
            .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
        ]
        let drawing = try await drawn(part, [.front])
        let volume = try #require(drawing.volume, "the drawing has no volume")
        #expect(abs(volume - (8000 - Double.pi * 3.2 * 3.2 * 10)) < 1e-3, "\(volume) mm³")
        #expect(drawing.material == nil, "the engine knows no material; the part builder tells it")
    }

    @Test func aChamferedEdgeIsOneStraightDiagonalBetweenALevelAndAPlumbEdge() async throws {
        // The top edge at the front of a plate 40 × 30 × 10 cut by 2 mm: the left view looks along that edge and sees the corner cut off.
        let features: [CADFeature] = [
            .box("plate", size: [40, 30, 10]),
            CADFeature(kind: .chamfer, id: "cut", base: "plate", distance: 2, edges: "top", within: [[-1, -1, 9], [41, 1, 11]]),
        ]
        let side = try view(.left, in: try await drawn(features, [.left]))
        let cuts = CADSheet.chamfers(of: side)
        #expect(cuts.count == 1 && abs((cuts.first?.leg ?? 0) - 2) < 1e-6, "\(cuts) in \(lines(side.visible))")
    }

    /// A pipe of 40 and 32 across bent 90° round the y axis, then turned about that axis by `turn` degrees: the view along y sees each
    /// end of the pipe as a ring, and the projection splits a ring into arcs.
    private func bentPipe(turnedBy turn: Double = 0) -> [CADFeature] {
        var features: [CADFeature] = [
            CADFeature(kind: .revolve, id: "outer", sketch: .circle(radius: 20, at: [100, 0], plane: .xz), angle: 90, axis: "y"),
            CADFeature(kind: .revolve, id: "inner", sketch: .circle(radius: 16, at: [100, 0], plane: .xz), angle: 90, axis: "y"),
            .cut("pipe", base: "outer", tool: "inner"),
        ]
        if turn != 0 { features.append(.rotate("turned", base: "pipe", axis: "y", angle: .number(turn))) }
        return features
    }

    @Test func ringsTheProjectionCutsIntoPiecesAreWholeCircles() async throws {
        // Straight, the pieces of a ring are arcs of 90, 180 and 90 degrees. Whole, they are circles to be sized by their diameter, and
        // no roundings.
        let front = try view(.front, in: try await drawn(bentPipe(), [.front]))
        let seen = circles(front.visible).sorted { $0.radius < $1.radius }
        #expect(seen.count == 2 && abs(seen[0].radius - 16) < 1e-6 && abs(seen[1].radius - 20) < 1e-6, "\(seen)")
        #expect(seen.allSatisfy { near($0.centre, [100, 0]) }, "\(seen)")
        #expect(front.arcs.isEmpty, "the pieces of a whole circle are no roundings: \(front.arcs)")
        #expect(!lines(front.visible).contains { $0.count > 10 }, "no piece of the rings is left as a run of points")
    }

    @Test func aRingWhoseArcRunsPastTheStartOfTheTurnIsStillWhole() async throws {
        // Turned by 30° in the picture, the pieces of each ring are 30° on from where they were: the last of them now straddles the
        // direction of the x axis, which is where the turn is counted from.
        let front = try view(.front, in: try await drawn(bentPipe(turnedBy: 30), [.front]))
        let seen = circles(front.visible).sorted { $0.radius < $1.radius }
        #expect(seen.count == 2 && abs(seen[0].radius - 16) < 1e-6 && abs(seen[1].radius - 20) < 1e-6, "\(seen)")
        #expect(seen.allSatisfy { near($0.centre, seen[0].centre) && abs(simd_length($0.centre) - 100) < 1e-6 }, "\(seen)")
        #expect(front.arcs.isEmpty, "\(front.arcs)")
    }

    @Test func aShaftWithAKeywaySeenEndOnIsSizedByItsDiameterOnTheSheet() async throws {
        // The keyway takes 35° of the circle at the top: what is left of it is one or two arcs, and no radius is written of them.
        let shaft: [CADFeature] = [
            .cylinder("shaft", radius: 10, height: 100), .box("key", size: [6, 4, 100], at: [-3, 7, 0]),
            .cut("keyed", base: "shaft", tool: "key"),
        ]
        let sheet = try CADSheet(try await drawn(shaft, [.front, .top]), title: "shaft", date: SheetFixtures.day)
        #expect(sheet.dimensions.contains("Ø20") && !sheet.dimensions.contains { $0.contains("R10") }, "\(sheet.dimensions)")
    }

    @Test func aRoundWhoseEdgeIsASplineIsDrawnAsACircle() async throws {
        // A loft through circles of 20, 50 and 20 along x: its edges are splines, which the view looking along the axis sees as a circle of
        // radius 10 at the ends and one of 25 at the belly.
        let through: [CADSketch] = [
            .circle(radius: 10, plane: .yz), .circle(radius: 25, plane: .yz, offset: 40), .circle(radius: 10, plane: .yz, offset: 80),
        ]
        let end = try view(.left, in: try await drawn([.loft("body", sections: through)], [.left]))
        let seen = circles(end.visible)
        let radii = seen.map(\.radius).sorted()
        #expect(radii.count == 2 && abs(radii[0] - 10) < 1e-3 && abs(radii[1] - 25) < 1e-3, "\(seen)")
        #expect(seen.allSatisfy { near($0.centre, [0, 0], 1e-3) }, "\(seen)")
    }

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

    @Test func aBoreThatStopsShortIsGivenToTheSidesThatLookIntoItWithItsDepth() async throws {
        // A plate 40 × 30 × 10 drilled from its top: a hole 6 deep, a hole right through, a counterbore 3 deep round a hole through, and a
        // hole 7 deep with a counterbore 2 deep. The counterbore and the hole in its floor are a bore each, each as deep as its own wall.
        let plate = [
            CADFeature.box("plate", size: [40, 30, 10]),
            .hole("blind", base: "plate", at: [10, 15, 10], axis: "z", radius: 2, distance: -6),
            .hole("through", base: "blind", at: [20, 15, 10], axis: "z", radius: 2, distance: -10),
            .hole("bored", base: "through", at: [30, 15, 10], axis: "z", radius: 2, distance: -10, headRadius: 4, height: 3),
            .hole("both", base: "bored", at: [30, 5, 10], axis: "z", radius: 1.5, distance: -7, headRadius: 3, height: 2),
        ]
        let drawing = try await drawn(plate, [.top, .bottom, .front])
        let found = try view(.top, in: drawing).bores.sorted { ($0.centre.x, $0.centre.y, $0.radius) < ($1.centre.x, $1.centre.y, $1.radius) }
        #expect(
            found == [
                .init(centre: [10, 15], radius: 2, depth: 6), .init(centre: [30, 5], radius: 1.5, depth: 5), .init(centre: [30, 5], radius: 3, depth: 2),
                .init(centre: [30, 15], radius: 4, depth: 3),
            ], "\(found)")
        #expect(try view(.bottom, in: drawing).bores.isEmpty, "from below the blind holes are not seen and the others go through")
        #expect(try view(.front, in: drawing).bores.isEmpty, "seen from the side a hole is no circle")
    }

    @Test func aCountersinkAndABeveledHoleAreGivenWithTheAngleTheyInclude() async throws {
        // A plate 40 × 30 × 10 with a countersink of 90 degrees through it, a hole 6 deep with one of 120 degrees, and a hole of 20 across
        // through a second plate, bevelled by 2 at its mouth (a cone of 90 degrees between 12 and 10 in radius).
        let sunk = [
            CADFeature.box("plate", size: [40, 30, 10]),
            .hole("through", base: "plate", at: [10, 15, 10], axis: "z", radius: 2, distance: -10, headRadius: 4, angle: 90),
            .hole("blind", base: "through", at: [30, 15, 10], axis: "z", radius: 2, distance: -6, headRadius: 3.5, angle: 90),
            // Sunk from below: seen from above its cone narrows toward the viewer, and the hole there is a plain one through.
            .hole("below", base: "blind", at: [20, 15, 0], axis: "z", radius: 2, distance: 10, headRadius: 4, angle: 90),
        ]
        let seen = try await drawn(sunk, [.top, .bottom])
        let found = try view(.top, in: seen).bores.sorted { ($0.centre.x, $0.radius) < ($1.centre.x, $1.radius) }
        #expect(
            found == [
                .init(centre: [10, 15], radius: 4, depth: 2, angle: 90), .init(centre: [30, 15], radius: 2, depth: 4.5),
                .init(centre: [30, 15], radius: 3.5, depth: 1.5, angle: 90),
            ], "\(found)")
        #expect(try view(.bottom, in: seen).bores == [.init(centre: [20, -15], radius: 4, depth: 2, angle: 90)], "from below it is the mouth")
        let rim = [
            CADFeature.box("plate", size: [50, 50, 8]), .cylinder("bore", radius: 10, height: 10, at: [25, 25, -1]),
            .cut("holed", base: "plate", tool: "bore"), CADFeature(kind: .chamfer, id: "beveled", base: "holed", distance: 2, edges: "top", within: [[14, 14, -1], [36, 36, 9]]),
        ]
        let beveled = try view(.top, in: try await drawn(rim, [.top])).bores
        #expect(beveled == [.init(centre: [25, 25], radius: 12, depth: 2, angle: 90)], "\(beveled)")
    }

    @Test func theConeAtTheFloorOfADrilledHoleIsNoCountersink() async throws {
        // A plate 40 × 30 × 10 drilled 6 deep from its top by a tool with a point: the wall of 2 in radius is a bore, and the cone below it,
        // which widens toward the viewer like a countersink but has the wall round its mouth, is not.
        let point = CADSketch.polygon([[0, 2.3], [2, 4], [2, 11], [0, 11]], plane: .xz)
        let drilled = [
            CADFeature.box("plate", size: [40, 30, 10], at: [-20, -15, 0]),
            CADFeature(kind: .revolve, id: "drill", sketch: point, angle: 360, axis: "y"),
            .cut("drilled", base: "plate", tool: "drill"),
        ]
        let found = try view(.top, in: try await drawn(drilled, [.top])).bores
        #expect(found == [.init(centre: [0, 0], radius: 2, depth: 6)], "\(found)")
    }

    @Test func aTaperedHoleSeenFromItsNarrowEndIsNoCountersink() async throws {
        // A plate 40 × 30 × 10 with a hole through it that narrows upward, 3 in radius at the bottom and 2 at the top: from above its cone
        // is open at the narrow end and empty inside, but it widens away from the viewer; from below it widens toward the viewer.
        let taper = CADSketch.polygon([[0, -1], [3, -1], [2, 11], [0, 11]], plane: .xz)
        let plate = [
            CADFeature.box("plate", size: [40, 30, 10], at: [-20, -15, 0]),
            CADFeature(kind: .revolve, id: "pin", sketch: taper, angle: 360, axis: "y"),
            .cut("tapered", base: "plate", tool: "pin"),
        ]
        let seen = try await drawn(plate, [.top, .bottom])
        #expect(try view(.top, in: seen).bores.isEmpty)
        #expect(try view(.bottom, in: seen).bores.count == 1)
    }

    @Test func aPocketIsABoreAndNeitherABossNorAClosedCavityIs() async throws {
        // A block 40 × 30 × 10 with a round pocket 4 deep (a bore), a round boss on it, and a round cavity inside it that opens nowhere.
        let drawing = try await drawn(
            [
                .box("block", size: [40, 30, 10]),
                .hole("pocket", base: "block", at: [12, 15, 10], axis: "z", radius: 5, distance: -4),
                .cylinder("boss", radius: 4, height: 5, at: [30, 15, 10]),
                .union("both", base: "pocket", tool: "boss"),
                .cylinder("void", radius: 2, height: 3, at: [20, 15, 3.5]),
                .cut("cavity", base: "both", tool: "void"),
            ], [.top])
        let found = try view(.top, in: drawing).bores
        #expect(found == [.init(centre: [12, 15], radius: 5, depth: 4)], "\(found)")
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

    @Test func theRoundedCornersOfAPlateAreArcsWithTheirCentreRadiusAndTheDirectionOfTheirMiddle() async throws {
        let drawing = try await drawn(
            [.box("block", size: [40, 20, 10]), .fillet("round", base: "block", radius: 3, edges: "vertical")], [.top, .front])
        let top = try view(.top, in: drawing)
        let arcs = top.arcs.sorted { $0.middle < $1.middle }
        #expect(arcs.count == 4 && arcs.allSatisfy { abs($0.radius - 3) < 1e-6 }, "\(top.arcs)")
        // Lower left, lower right, upper right, upper left: each corner's arc is centred 3 mm in from both its sides.
        let wanted: [(centre: SIMD2<Double>, middle: Double)] = [([3, 3], -135), ([37, 3], -45), ([37, 17], 45), ([3, 17], 135)]
        for (arc, want) in zip(arcs, wanted) {
            #expect(near(arc.centre, want.centre) && abs(arc.middle - want.middle) < 1e-6 && abs(arc.span - 90) < 1e-6, "\(arc) for \(want)")
        }
        #expect(try view(.front, in: drawing).arcs.isEmpty, "seen from the side a rounded corner is a line")
    }

    @Test func aWholeCircleIsAHoleAndAnArcThatTurnsLittleIsNoRadiusToWrite() async throws {
        let drilled = try await drawn(
            [.box("block", size: [40, 20, 10]), .cylinder("bore", radius: 4, height: 10, at: [20, 10, 0]), .cut("plate", base: "block", tool: "bore")], [.top])
        #expect(try view(.top, in: drilled).arcs.isEmpty, "a hole is a circle, not an arc")
        // A strip cut from a disc of 50 mm radius has the disc's arc at each end: 60 mm wide it turns 74 degrees at each end, 20 mm
        // wide only 23, which is what the tip of a gear tooth does, and is no radius to write.
        func strip(_ width: Double) async throws -> [CADDrawing.Arc] {
            let features: [CADFeature] = [
                .cylinder("disc", radius: 50, height: 10), .box("band", size: [.number(width), 120, 10], at: [.number(-width / 2), -60, 0]),
                CADFeature(kind: .common, id: "strip", base: "disc", tool: "band"),
            ]
            return try view(.top, in: try await drawn(features, [.top])).arcs.sorted { $0.middle < $1.middle }
        }
        let wide = try await strip(60)
        #expect(wide.count == 2 && wide.allSatisfy { abs($0.radius - 50) < 1e-6 && near($0.centre, [0, 0]) }, "\(wide)")
        #expect(abs(wide[0].middle + 90) < 1e-6 && abs(wide[1].middle - 90) < 1e-6, "\(wide)")
        #expect(wide.allSatisfy { abs($0.span - 73.74) < 0.01 }, "the arc turns 2 asin(30 / 50) degrees: \(wide)")
        let narrow = try await strip(20)
        #expect(narrow.isEmpty, "\(narrow)")
    }

    @Test func theTipOfAnArcThatTurnsLittleIsInTheLineSoTheViewIsAsLongAsThePartIs() async throws {
        // A strip cut from a disc of 50 mm radius reaches 50 mm out at the tip of the arc at each end; a polyline kept to 0.02 mm of the
        // curve may have no point there, and the drawing would write 99.96 for the 100 mm of the part. Up and down, and right and left,
        // from a disc whose circles start at the x axis and from one turned 30 degrees, whose circles start elsewhere.
        for width in [12.0, 14, 18, 22] {
            for along in [1, 0] {
                for turn in [0.0, 30] {
                    var size: [CADValue] = [.number(width), .number(width), 10], at: [CADValue] = [.number(-width / 2), .number(-width / 2), 0]
                    size[along] = 120
                    at[along] = -60
                    let features: [CADFeature] = [
                        .cylinder("disc", radius: 50, height: 10), .rotate("turned", base: "disc", axis: "z", angle: .number(turn)),
                        .box("band", size: size, at: at), CADFeature(kind: .common, id: "strip", base: "turned", tool: "band"),
                    ]
                    let bounds = try view(.top, in: try await drawn(features, [.top])).bounds
                    let (long, across) = (bounds.size[along], bounds.size[1 - along])
                    #expect(
                        abs(long - 100) < 1e-6 && abs(across - width) < 1e-6,
                        "a strip \(width) mm wide, long along \(along == 1 ? "y" : "x"), the disc turned \(turn)°: \(bounds)")
                }
            }
        }
    }

    @Test func anArcThatStopsShortOfItsTipHasNoPointAtTheTip() async throws {
        // The strip from x = 10 to x = 40 of the disc: its arcs run from 37 to 78 degrees and the tip, at 90, is past their end.
        let features: [CADFeature] = [
            .cylinder("disc", radius: 50, height: 10), .box("band", size: [30, 120, 10], at: [10, -60, 0]),
            CADFeature(kind: .common, id: "strip", base: "disc", tool: "band"),
        ]
        let bounds = try view(.top, in: try await drawn(features, [.top])).bounds
        #expect(abs(bounds.low.x - 10) < 1e-6 && abs(bounds.high.x - 40) < 1e-6, "\(bounds)")
        #expect(abs(bounds.high.y - 2400.0.squareRoot()) < 1e-3 && abs(bounds.low.y + 2400.0.squareRoot()) < 1e-3, "\(bounds)")
    }

    @Test func aSectionHasTheCutFaceAsLoopsNoHiddenLinesAndTheTopViewShowsWhereItWasCut() async throws {
        // A plate 40 × 20 × 10 with a hole of 8 mm through it along z at (20, 10), cut across y halfway, which is through the hole.
        let drawing = try await drawn(
            [.box("plate", size: [40, 20, 10]), .cylinder("pin", radius: 4, height: 10, at: [20, 10, 0]), .cut("holed", base: "plate", tool: "pin")],
            [.front, .top], section: .init(side: .front, at: nil))
        let front = try view(.front, in: drawing)
        let cut = try #require(front.cut)
        #expect(abs(cut.at - 10) < 1e-9, "halfway through the part when no place is given: \(cut.at)")
        // The plane meets the plate in two slabs, 16 mm wide and 10 tall: the hole is no material.
        #expect(cut.loops.count == 2 && abs(cut.loops.map(area).reduce(0, +) - 320) < 1e-6, "\(cut.loops)")
        #expect(cut.owners == [0, 0], "one part: both slabs are of it")
        #expect(front.hidden.isEmpty, "a section shows no hidden edges")
        // The two walls of the hole, cut through, stand where the cut face ends.
        let upright = lines(front.visible).filter { $0.count == 2 && abs($0[0].x - $0[1].x) < 1e-9 }.map { $0[0].x }
        #expect(upright.contains { abs($0 - 16) < 1e-6 } && upright.contains { abs($0 - 24) < 1e-6 }, "\(front.visible)")
        // The top view looks along the plane, which it draws as a line across the part; the viewer looks toward the back, up the sheet.
        let top = try view(.top, in: drawing)
        let line = try #require(top.cutLine)
        #expect(near(line.from, [0, 10]) && near(line.to, [40, 10]) && near(line.look, [0, 1]), "\(line)")
        #expect(top.cut == nil && front.cutLine == nil, "the section has no line of its own, the other view no cut face")
    }

    @Test func theHalfBetweenThePlaneAndTheViewerIsTakenAwayWhetherTheViewerIsAboveOrInFront() async throws {
        // A pin 3 mm in radius stands on a plate 40 × 20 × 10, from z = 10 to 15. Cut across z at 4 and seen from above, the pin
        // goes with the half above the plane, and the cut face is the whole plate.
        let pinned: [CADFeature] = [.box("plate", size: [40, 20, 10]), .cylinder("pin", radius: 3, height: 5, at: [20, 10, 10]), .union("both", base: "plate", tool: "pin")]
        let above = try await drawn(pinned, [.top, .front], section: .init(side: .top, at: 4))
        let top = try view(.top, in: above)
        #expect(circles(top.visible).isEmpty, "the pin is above the plane: \(top.visible)")
        let face = try #require(top.cut)
        #expect(face.at == 4 && face.loops.count == 1 && abs(area(face.loops[0]) - 800) < 1e-6, "\(face)")
        // The front view sees the plane edge-on at the height of the cut, and the viewer looks down.
        let line = try #require(try view(.front, in: above).cutLine)
        #expect(near(line.from, [0, 4]) && near(line.to, [40, 4]) && near(line.look, [0, -1]), "\(line)")

        // A lug stands out of the front of the plate, from y = -5 to 0. Cut across y at 10 and seen from the front, it goes with the
        // half in front of the plane: what is left is a block 40 wide and 10 tall, four edges.
        let lugged: [CADFeature] = [.box("plate", size: [40, 20, 10]), .box("lug", size: [10, 5, 4], at: [15, -5, 3]), .union("both", base: "plate", tool: "lug")]
        let front = try view(.front, in: try await drawn(lugged, [.front], section: .init(side: .front, at: 10)))
        #expect(front.visible.count == 4 && near(front.bounds.low, [0, 0]) && near(front.bounds.high, [40, 10]), "\(front.visible)")
    }

    @Test func aSectionIsRefusedWhereItCannotBeCut() async throws {
        let plate: [CADFeature] = [.box("plate", size: [40, 20, 10])]
        let outside = await refusal(plate, [.front], .init(side: .front, at: 25))
        #expect(outside?.contains("misses the part") == true, "the plate spans y 0 to 20: \(String(describing: outside))")
        let slanted = await refusal(plate, [.iso], .init(side: .iso, at: nil))
        #expect(slanted?.contains("isometric") == true, "\(String(describing: slanted))")
        let missing = await refusal(plate, [.top], .init(side: .front, at: nil))
        #expect(missing?.contains("not among the views") == true, "\(String(describing: missing))")
    }
}

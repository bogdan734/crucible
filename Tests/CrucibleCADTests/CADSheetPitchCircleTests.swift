import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The circle that equal holes stand on, at equal angles apart: drawn in centre line and sized, since the hole sizes alone do not
/// say where the holes are. Drawings are made by hand, as in `CADSheetTests`.
@Suite struct CADSheetPitchCircleTests {
    /// `count` points at equal angles on the circle of `radius` about `centre`, the first at `turn` radians.
    private func ring(_ count: Int, radius: Double, centre: SIMD2<Double> = [0, 0], turn: Double = 0) -> [SIMD2<Double>] {
        (0..<count).map { centre + radius * SIMD2(cos(turn + 2 * .pi * Double($0) / Double(count)), sin(turn + 2 * .pi * Double($0) / Double(count))) }
    }

    private func sheet(holes: [SIMD2<Double>], radius: Double, size: (Double, Double, Double) = (100, 100, 10)) throws -> CADSheet {
        let drawing = SheetFixtures.block(size.0, size.1, size.2, holes: holes.map { (x: $0.x, y: $0.y, r: radius) })
        return try CADSheet(drawing, title: "flange", date: SheetFixtures.day)
    }

    private func centreCircles(_ sheet: CADSheet) -> [(centre: SIMD2<Double>, radius: Double)] {
        sheet.items.compactMap { item in
            if case .circle(let centre, let radius, .centre) = item { (centre, radius) } else { nil }
        }
    }

    @Test func theGapsBetweenHolesComeNearestToTheDirectionFirst() {
        // Six holes at 0, 60, 120 degrees and so on: the gaps are at 30, 90, 150, 210, 270 and 330.
        let gaps = CADSheet.BoltCircle(centre: .zero, radius: 10, count: 6, turn: 0).gaps(nearest: -45)
        #expect(gaps.count == 6 && zip(gaps, [330, 270, 30, 210, 90, 150]).allSatisfy { abs($0 - $1) < 1e-9 }, "\(gaps)")
    }

    @Test func holesAtEqualAnglesOnOneCircleAreABoltCircleHoweverItIsTurned() throws {
        let found = try #require(CADSheet.boltCircle(through: ring(6, radius: 35, centre: [50, 40])))
        #expect(found.count == 6 && abs(found.radius - 35) < 1e-9 && simd_distance(found.centre, [50, 40]) < 1e-9, "\(found)")
        for count in [3, 4, 5, 8, 12] {
            let turned = try #require(CADSheet.boltCircle(through: ring(count, radius: 20, turn: 0.3)), "\(count) holes")
            #expect(turned.count == count && abs(turned.radius - 20) < 1e-9, "\(count) holes: \(turned)")
        }
    }

    @Test func holesThatAreNotAtEqualAnglesOnOneCircleAreNot() {
        // The corners of a rectangle lie on a circle, but at two different angles apart: the holes of a plate, not of a flange.
        #expect(CADSheet.boltCircle(through: [[0, 0], [60, 0], [60, 30], [0, 30]]) == nil)
        #expect(CADSheet.boltCircle(through: [[0, 0], [10, 0], [20, 0]]) == nil, "in a line")
        #expect(CADSheet.boltCircle(through: ring(2, radius: 10)) == nil, "two holes stand on any number of circles")
        var off = ring(6, radius: 35)
        off[2] += [0.5, 0]
        #expect(CADSheet.boltCircle(through: off) == nil, "one hole half a millimetre off the circle")
        var late = ring(6, radius: 35)
        let slide = 0.05  // radians: three degrees along the circle, on the circle
        late[3] = SIMD2(late[3].x * cos(slide) - late[3].y * sin(slide), late[3].x * sin(slide) + late[3].y * cos(slide))
        #expect(CADSheet.boltCircle(through: late) == nil, "one hole slid along the circle, the angles no longer equal")
    }

    @Test func aBoltCircleIsDrawnInCentreLineAndItsDiameterIsWrittenAfterTheHoles() throws {
        let flange = try sheet(holes: ring(6, radius: 35, centre: [50, 50]), radius: 4.5)
        #expect(flange.dimensions == ["100", "10", "100", "6× Ø9", "Ø70"], "\(flange.dimensions)")
        let circles = centreCircles(flange)
        let circle = try #require(circles.first)
        #expect(circles.count == 1)
        let top = try #require(flange.placements.first { $0.side == .top })
        let factor = flange.scale.factor
        #expect(abs(circle.radius - 35 * factor) < 1e-9, "\(circle.radius) on paper at \(flange.scale.label)")
        #expect(simd_distance(circle.centre, top.low + SIMD2(50, 50) * factor) < 1e-9, "\(circle.centre)")
        let words = flange.items.compactMap { item -> String? in if case .text(let text, _, _, _) = item { text } else { nil } }
        #expect(words.contains("Ø70") && words.contains("6× Ø9"))
    }

    @Test func theFourCornersOfAPlateAreNotABoltCircleAndNeitherAreHolesInARow() throws {
        let corners: [SIMD2<Double>] = [[10, 10], [90, 10], [90, 40], [10, 40]]
        let plate = try sheet(holes: corners, radius: 3, size: (100, 50, 6))
        #expect(plate.dimensions == ["100", "6", "50", "4× Ø6", "0", "10", "90", "0", "10", "40"], "located one by one: \(plate.dimensions)")
        #expect(centreCircles(plate).isEmpty)
        let row = try sheet(holes: [[20, 25], [40, 25], [60, 25], [80, 25]], radius: 3, size: (100, 50, 6))
        #expect(row.dimensions == ["100", "6", "50", "4× Ø6", "0", "20", "40", "60", "80"] && centreCircles(row).isEmpty, "\(row.dimensions)")
    }

    @Test func twoSizesOfHoleOnOneBoltCircleShareItsLineAndItsDiameter() throws {
        // Six counterbores of 9.5 and the six holes of 5.5 in their floors stand on one circle of 70: it is drawn and sized once.
        let stands = ring(6, radius: 35, centre: [50, 50])
        let drawing = SheetFixtures.block(
            100, 100, 10, holes: stands.map { (x: $0.x, y: $0.y, r: 4.75) } + stands.map { (x: $0.x, y: $0.y, r: 2.75) })
        let counterbored = try CADSheet(drawing, title: "flange", date: SheetFixtures.day)
        #expect(counterbored.dimensions == ["100", "10", "100", "6× Ø9.5", "Ø70", "6× Ø5.5"], "\(counterbored.dimensions)")
        #expect(centreCircles(counterbored).count == 1)
    }

    @Test func holesOfDifferentSizesAreNotOneBoltCircleAndEachSizeGetsItsOwn() throws {
        // Six holes of 9 mm and six of 5 mm on the same circle, at the same six angles turned apart by 30 degrees: each size is a
        // bolt circle of its own, but the twelve together are not a count of one size.
        let big = ring(6, radius: 35, centre: [50, 50]), small = ring(6, radius: 20, centre: [50, 50], turn: .pi / 6)
        let drawing = SheetFixtures.block(
            100, 100, 10, holes: big.map { (x: $0.x, y: $0.y, r: 4.5) } + small.map { (x: $0.x, y: $0.y, r: 2.5) })
        let both = try CADSheet(drawing, title: "flange", date: SheetFixtures.day)
        #expect(both.dimensions == ["100", "10", "100", "6× Ø9", "Ø70", "6× Ø5", "Ø40"], "\(both.dimensions)")
        #expect(centreCircles(both).count == 2)
    }
}

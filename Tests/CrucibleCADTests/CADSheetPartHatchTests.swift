import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The cut faces of the parts of an assembly are hatched part by part, and parts that meet are hatched in different ways, so that
/// the line between them can be told (ISO 128-50). The drawings are made by hand, as the engine would give them.
@Suite struct CADSheetPartHatchTests {
    private typealias Line = (from: SIMD2<Double>, to: SIMD2<Double>)

    private func rectangle(_ low: SIMD2<Double>, _ high: SIMD2<Double>) -> [SIMD2<Double>] {
        [low, [high.x, low.y], high, [low.x, high.y]]
    }

    /// A block 100 × 50 × 30 seen from the front as a section at 1:1 whose cut face is `loops`, `owners` saying whose each is; the
    /// lines of its hatch, in the frame of the view.
    private func hatch(_ loops: [[SIMD2<Double>]], owners: [Int]) throws -> [Line] {
        var drawing = SheetFixtures.block(100, 50, 30)
        let front = try #require(drawing.views.firstIndex { $0.side == .front })
        drawing.views[front].cut = .init(at: 25, loops: loops, owners: owners)
        let sheet = try SheetFixtures.sheet(drawing)
        let low = try #require(sheet.placements.first { $0.side == .front }).low
        return sheet.items.compactMap { item in
            guard case .polyline(let points, .hatch) = item, points.count == 2 else { return nil }
            return (points[0] - low, points[1] - low)
        }
    }

    /// The lines whose middle lies in the stretch of x.
    private func lines(_ all: [Line], from low: Double, to high: Double) -> [Line] {
        all.filter { ($0.from.x + $0.to.x) / 2 > low && ($0.from.x + $0.to.x) / 2 < high }
    }

    private func rises(_ line: Line) -> Bool { line.to.x > line.from.x && abs((line.to.x - line.from.x) - (line.to.y - line.from.y)) < 1e-9 }
    private func falls(_ line: Line) -> Bool { line.to.x > line.from.x && abs((line.to.x - line.from.x) + (line.to.y - line.from.y)) < 1e-9 }

    @Test func partsThatMeetAreHatchedTheOtherWay() throws {
        let all = try hatch([rectangle([0, 0], [40, 30]), rectangle([40, 0], [100, 30])], owners: [0, 1])
        let left = lines(all, from: 0, to: 40), right = lines(all, from: 40, to: 100)
        #expect(!left.isEmpty && left.allSatisfy(rises), "the first part climbs to the right")
        #expect(!right.isEmpty && right.allSatisfy(falls), "the part that meets it falls to the right")
    }

    @Test func partsThatAreApartAreHatchedAlike() throws {
        let all = try hatch([rectangle([0, 0], [40, 30]), rectangle([60, 0], [100, 30])], owners: [0, 1])
        #expect(all.count > 10 && all.allSatisfy(rises))
    }

    @Test func aClearanceOfAHairlineStillCountsAsMeeting() throws {
        let close = try hatch([rectangle([0, 0], [40, 30]), rectangle([40.5, 0], [100, 30])], owners: [0, 1])
        #expect(lines(close, from: 40, to: 100).allSatisfy(falls) && !lines(close, from: 40, to: 100).isEmpty, "a bolt in its hole is a hairline from the plate")
        let wider = try hatch([rectangle([0, 0], [40, 30]), rectangle([42, 0], [100, 30])], owners: [0, 1])
        #expect(wider.allSatisfy(rises), "2 mm of paper is a gap that can be seen")
    }

    @Test func aPartThatMeetsTheTwoOthersIsHatchedFinerStill() throws {
        let all = try hatch([rectangle([0, 0], [40, 15]), rectangle([40, 0], [100, 15]), rectangle([0, 15], [100, 30])], owners: [0, 1, 2])
        let top = all.filter { ($0.from.y + $0.to.y) / 2 > 15 }
        #expect(!top.isEmpty && top.allSatisfy(rises), "the third way climbs like the first")
        // Across, its lines are 1.5 mm apart: x - y is 1.5 √2 greater from each to the next.
        let offsets = Set(top.map { (($0.from.x - $0.from.y) * 1000).rounded() }).sorted()
        #expect(offsets.count > 5)
        for (first, second) in zip(offsets, offsets.dropFirst()) {
            #expect(abs(second - first - 1.5 * 2.0.squareRoot() * 1000) <= 1, "\(first) \(second)")
        }
    }

    @Test func aChainOfPartsGoesBackToTheFirstWay() throws {
        let all = try hatch([rectangle([0, 0], [30, 30]), rectangle([30, 0], [60, 30]), rectangle([60, 0], [90, 30])], owners: [0, 1, 2])
        #expect(lines(all, from: 0, to: 30).allSatisfy(rises) && lines(all, from: 60, to: 90).allSatisfy(rises))
        #expect(lines(all, from: 30, to: 60).allSatisfy(falls))
    }

    @Test func theLoopsOfOnePartAreHatchedAlikeAroundAPartInTheHole() throws {
        let all = try hatch([rectangle([0, 0], [30, 30]), rectangle([30, 0], [50, 30]), rectangle([50, 0], [100, 30])], owners: [0, 1, 0])
        #expect(lines(all, from: 0, to: 30).allSatisfy(rises) && lines(all, from: 50, to: 100).allSatisfy(rises))
        #expect(!lines(all, from: 30, to: 50).isEmpty && lines(all, from: 30, to: 50).allSatisfy(falls), "the pin in the hole")
    }

    /// How far apart the lines are across, in mm: x - y of each line, in thousandths, from one to the next.
    private func spacings(_ lines: [Line]) -> [Double] {
        let offsets = Set(lines.map { (($0.from.x - $0.from.y) * 1000).rounded() }).sorted()
        return zip(offsets, offsets.dropFirst()).map { ($1 - $0) / 1000 / 2.0.squareRoot() }
    }

    @Test func aCutFaceTooSmallForTheSpacingIsHatchedFinerWhileABigOneKeepsIt() throws {
        // 2 mm by 2.5 mm: at 3 mm across, the lines would be 4.2 mm apart in x - y, one or two of them and short.
        let all = try hatch([rectangle([0, 0], [60, 30]), rectangle([70, 0], [72, 2.5])], owners: [0, 0])
        let small = lines(all, from: 70, to: 72)
        #expect(small.count >= 3 && small.allSatisfy(rises), "\(small.count) lines")
        let big = spacings(lines(all, from: 0, to: 60))
        #expect(big.count > 10 && big.allSatisfy { abs($0 - 3) < 1e-3 }, "the big face keeps 3 mm: \(big)")
    }

    @Test func theSpacingOfASmallFaceGrowsWithItsSizeAndIsNeverFinerThanAFewTenthsOfAMillimetre() throws {
        let tiny = try hatch([rectangle([0, 0], [60, 30]), rectangle([70, 0], [71, 1])], owners: [0, 0])
        let spacing = spacings(lines(tiny, from: 70, to: 71))
        #expect(!spacing.isEmpty && spacing.allSatisfy { abs($0 - 0.7) < 1e-3 }, "no finer than 0.7 mm: \(spacing)")
        // 3 mm by 3 mm is 6 mm in x - y, a third of it 2 mm: three lines in all, a step of √2 mm across.
        let middling = try hatch([rectangle([0, 0], [60, 30]), rectangle([70, 0], [73, 3])], owners: [0, 0])
        let wider = spacings(lines(middling, from: 70, to: 73))
        #expect(!wider.isEmpty && wider.allSatisfy { abs($0 - 6 / (3 * 2.0.squareRoot())) < 1e-3 }, "\(wider)")
    }

    @Test func aSmallHoleInAPartStaysClearAndTheFaceAroundItKeepsItsSpacing() throws {
        let all = try hatch([rectangle([0, 0], [60, 30]), rectangle([20, 10], [24, 14])], owners: [0, 0])
        // A line that crossed the hole would be one long stretch, whose middle may lie anywhere: walk along each.
        let inside = all.filter { line in
            (0...1000).contains { step in
                let point = line.from + (line.to - line.from) * (Double(step) / 1000)
                return point.x > 20.01 && point.x < 23.99 && point.y > 10.01 && point.y < 13.99
            }
        }
        #expect(inside.isEmpty, "the hole is hatched: \(inside)")
        #expect(spacings(all).allSatisfy { abs($0 - 3) < 1e-3 }, "a hole is no face of its own: \(spacings(all))")
    }

    @Test func theSizeOfASmallFaceIsMeasuredAcrossTheLinesOfItsHatch() {
        // A parallelogram: 4 mm wide in x - y, the way rising lines are counted, and 12 mm in x + y, the way falling ones are.
        let face: [[SIMD2<Double>]] = [[[0, 0], [4, 0], [8, 4], [4, 4]]]
        func spacing(rising: Bool) -> [Double] {
            let lines = CADSheet.hatching(facesOf: face, spacing: 3, rising: rising)
            let offsets = Set(lines.map { (((rising ? $0.from.x - $0.from.y : $0.from.x + $0.from.y)) * 1000).rounded() }).sorted()
            return zip(offsets, offsets.dropFirst()).map { ($1 - $0) / 1000 / 2.0.squareRoot() }
        }
        #expect(spacing(rising: true).allSatisfy { abs($0 - 4 / (3 * 2.0.squareRoot())) < 1e-3 }, "\(spacing(rising: true))")
        #expect(spacing(rising: false).allSatisfy { abs($0 - 12 / (3 * 2.0.squareRoot())) < 1e-3 }, "\(spacing(rising: false))")
    }
}

import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A circle that is the whole outline of a view is sized by its diameter, and the sizes that view shows across and up are not written
/// again: a flange has "Ø120", not also "120" twice. Drawings are made by hand, as in `CADSheetTests`.
@Suite struct CADSheetDiameterTests {
    private func view(_ side: CADDrawing.Side, _ visible: [CADDrawing.Stroke]) -> CADDrawing.View {
        .init(side: side, visible: visible, smooth: [], hidden: [])
    }

    private func written(_ views: [CADDrawing.View]) throws -> [String] {
        try SheetFixtures.sheet(CADDrawing(views: views)).dimensions
    }

    @Test func aDiscIsSizedByItsDiameterAndItsThicknessAlone() throws {
        // 60 mm across and 10 thick, standing on its face: the top is a circle of 60 that shows the width and the depth.
        let disc = try written([
            view(.front, SheetFixtures.rectangle([0, 0], [60, 10])), view(.top, [.circle(centre: [30, 30], radius: 30)]),
            view(.left, SheetFixtures.rectangle([-60, 0], [0, 10])),
        ])
        #expect(disc == ["10", "Ø60"], "\(disc)")
    }

    @Test func aCupHasItsHeightAndTheDiametersOfItsRings() throws {
        let rings: [CADDrawing.Stroke] = [.circle(centre: [30, 30], radius: 30), .circle(centre: [30, 30], radius: 27)]
        let cup = try written([
            view(.front, SheetFixtures.rectangle([0, 0], [60, 80])), view(.top, rings), view(.left, SheetFixtures.rectangle([-60, 0], [0, 80])),
        ])
        #expect(cup == ["80", "Ø60", "Ø54"], "\(cup)")
    }

    @Test func aCylinderLyingDownIsGivenItsWidthByTheFrontAndTheRestByTheCircleOfItsEnd() throws {
        // 100 long along x, 20 across: the left view is the circle, which shows the depth and the height.
        let rod = try written([
            view(.front, SheetFixtures.rectangle([0, 0], [100, 20])), view(.top, SheetFixtures.rectangle([0, 0], [100, 20])),
            view(.left, [.circle(centre: [-10, 10], radius: 10)]),
        ])
        #expect(rod == ["100", "Ø20"], "\(rod)")
    }

    @Test func aCircleThatIsOnlyPartOfTheOutlineLeavesTheSizesAlone() throws {
        // A boss of 20 in the middle of a plate of 60 × 40: the plate is the outline, the circle a feature on it.
        let plate = try written([
            view(.front, SheetFixtures.rectangle([0, 0], [60, 10])),
            view(.top, SheetFixtures.rectangle([0, 0], [60, 40]) + [.circle(centre: [30, 20], radius: 10)]),
            view(.left, SheetFixtures.rectangle([-40, 0], [0, 10])),
        ])
        #expect(plate.prefix(3) == ["60", "10", "40"], "\(plate)")
    }

    @Test func aCircleJustUnderTheOutlineIsNotTheOutline() throws {
        // The rectangle is 60 across; a circle of 59.98 inside it is a hole, and the width stays.
        let near = try written([
            view(.front, SheetFixtures.rectangle([0, 0], [60, 10])),
            view(.top, SheetFixtures.rectangle([0, 0], [60, 60]) + [.circle(centre: [30, 30], radius: 29.99)]),
            view(.left, SheetFixtures.rectangle([-60, 0], [0, 10])),
        ])
        #expect(near.prefix(3) == ["60", "10", "60"], "\(near)")
    }

    @Test func aCircleAsWideAsTheViewButNotAsTallIsNotTheOutline() throws {
        // 60 across and 80 tall, with a circle of 60 in it: a round-ended plate, whose height has to be written.
        let slot = try written([
            view(.front, SheetFixtures.rectangle([0, 0], [60, 10])),
            view(.top, SheetFixtures.rectangle([0, 0], [60, 80]) + [.circle(centre: [30, 30], radius: 30)]),
            view(.left, SheetFixtures.rectangle([-80, 0], [0, 10])),
        ])
        #expect(slot.prefix(3) == ["60", "10", "80"], "\(slot)")
    }

    @Test func aPartSeenOnlyFromTheSideKeepsItsWidth() throws {
        // No circle is drawn, so nothing says the 60 is a diameter that is written somewhere else.
        let side = try written([view(.front, SheetFixtures.rectangle([0, 0], [60, 80]))])
        #expect(side == ["60", "80"], "\(side)")
    }
}

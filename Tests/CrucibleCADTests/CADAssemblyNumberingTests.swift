import Foundation
import Testing

@testable import CrucibleCAD

/// The anchors of the views, which the engine gives for the parts in the order they were put in, numbered as the lines of the bill.
@Suite struct CADAssemblyNumberingTests {
    private func view(_ side: CADDrawing.Side, parts: [Int]) -> CADDrawing.View {
        CADDrawing.View(side: side, visible: [], smooth: [], hidden: [], anchors: parts.map { CADDrawing.Anchor(item: $0, points: [[Double($0), 0]]) })
    }

    private func items(_ views: [CADDrawing.View], _ side: CADDrawing.Side) -> [Int] {
        views.first { $0.side == side }?.anchors.map(\.item) ?? []
    }

    /// Parts 1 and 2 are equal and are line 1 of the bill; part 3 is line 2.
    private let itemOf = [1, 1, 2]

    @Test func aLineTheIsometricViewNumbersIsNotNumberedAgainOnTheSection() {
        // The section shows part 2, the twin of part 1, and part 3, which the isometric view hides.
        let numbered = CADAssembly.numbered([view(.front, parts: [2, 3]), view(.iso, parts: [1])], by: itemOf)
        #expect(items(numbered, .iso) == [1])
        #expect(items(numbered, .front) == [2], "line 1 has its balloon on the isometric view; line 2 gets one on the section")
    }

    @Test func theIsometricViewComesFirstWhicheverOrderTheViewsAreIn() {
        let numbered = CADAssembly.numbered([view(.iso, parts: [1]), view(.front, parts: [2, 3])], by: itemOf)
        #expect(items(numbered, .iso) == [1] && items(numbered, .front) == [2])
    }

    @Test func aLineIsNumberedOnTheFirstOfTheOtherViewsThatShowsIt() {
        let numbered = CADAssembly.numbered([view(.top, parts: [3]), view(.front, parts: [3]), view(.iso, parts: [])], by: itemOf)
        #expect(items(numbered, .top) == [2] && items(numbered, .front).isEmpty)
    }

    @Test func thePointsOfPartsOfOneLineGoTogetherInTheirView() throws {
        let numbered = CADAssembly.numbered([view(.iso, parts: [1, 2, 3])], by: itemOf)
        #expect(items(numbered, .iso) == [1, 2])
        #expect(try #require(numbered[0].anchors.first { $0.item == 1 }).points == [[1, 0], [2, 0]])
    }
}

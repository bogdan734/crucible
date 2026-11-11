import Foundation
import simd

@testable import CrucibleCAD

/// Drawings made by hand, as the engine would give them for a block with its corner at the origin.
enum SheetFixtures {
    static let day = Date(timeIntervalSince1970: 1_699_963_200)  // 2023-11-14 at noon, UTC

    static func rectangle(_ low: SIMD2<Double>, _ high: SIMD2<Double>) -> [CADDrawing.Stroke] {
        [
            .line([low, [high.x, low.y]]), .line([[high.x, low.y], high]), .line([high, [low.x, high.y]]), .line([[low.x, high.y], low]),
        ]
    }

    /// A block w × d × h seen from the front, the top, the left and the isometric corner, with round holes through it.
    static func block(_ w: Double, _ d: Double, _ h: Double, holes: [(x: Double, y: Double, r: Double)] = []) -> CADDrawing {
        let around = holes.map { CADDrawing.Stroke.circle(centre: [$0.x, $0.y], radius: $0.r) }
        return CADDrawing(views: [
            .init(side: .front, visible: rectangle([0, 0], [w, h]), smooth: [], hidden: []),
            .init(side: .top, visible: rectangle([0, 0], [w, d]) + around, smooth: [], hidden: []),
            .init(side: .left, visible: rectangle([-d, 0], [0, h]), smooth: [], hidden: []),
            .init(side: .iso, visible: rectangle([0, -3], [0.7 * (w + d), h + 0.4 * (w + d)]), smooth: [], hidden: []),
        ])
    }

    /// On A4, which the tests of the sheet were written for: a long list of parts would otherwise be given a larger paper.
    static func sheet(_ drawing: CADDrawing, title: String = "bracket") throws -> CADSheet {
        try CADSheet(drawing, title: title, date: day, paper: .a4)
    }
}

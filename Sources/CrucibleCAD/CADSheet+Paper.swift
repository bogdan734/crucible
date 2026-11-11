import Foundation
import simd

extension CADSheet {
    /// A sheet of paper, across: its size in mm and where the frame, the title block and the room for the views stand on it. The frame is
    /// 10 mm in from the edge; the title block, 120 mm wide and 24 high, stands in the lower right corner of the frame; the views have
    /// the room in the frame above the title block and 10 mm down from its top. `listRows` is how many lines of the parts of an
    /// assembly its list holds before it is cut short: a larger paper takes a longer list.
    public struct Paper: Equatable, Sendable {
        public let name: String
        public let size: SIMD2<Double>
        let listRows: Int

        public static let a4 = Paper(name: "A4", size: [297, 210], listRows: 12)
        public static let a3 = Paper(name: "A3", size: [420, 297], listRows: 24)
        public static let a2 = Paper(name: "A2", size: [594, 420], listRows: 40)
        /// From the smallest to the largest.
        public static let all = [a4, a3, a2]

        /// The paper called `name`, in capitals or not.
        public static func named(_ name: String) -> Paper? { all.first { $0.name.lowercased() == name.lowercased() } }

        /// The smallest paper whose list holds `lines`; the largest when none does.
        static func holding(lines: Int) -> Paper { all.first { $0.listRows >= lines } ?? a2 }

        var frameBox: (low: SIMD2<Double>, high: SIMD2<Double>) { (SIMD2(10, 10), size - 10) }
        var titleBlock: (low: SIMD2<Double>, high: SIMD2<Double>) { (SIMD2(size.x - 130, 10), SIMD2(size.x - 10, 34)) }
        var area: (low: SIMD2<Double>, high: SIMD2<Double>) { (SIMD2(10, 34), SIMD2(size.x - 10, size.y - 20)) }
    }
}

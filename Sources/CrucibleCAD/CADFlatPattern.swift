import Foundation
import simd

/// A sheet-metal part laid out flat: the blank to cut and the lines it is bent along, in millimetres on the plane of the sheet,
/// seen along the axis its walls rise on from the positive side (from above for a sheet that lies flat), x to the right and y up.
/// The side does not depend on which way the walls bend, so a blank does not turn over when its flanges do.
public struct CADFlatPattern: Equatable, Sendable {
    /// Where the neutral line of a bend lies, as a part of the thickness counted from the inside of the bend: the bend takes
    /// angle × (radius + k × thickness) of the flat sheet. 0.44 is a middle value between the 0.33 to 0.5 that sources give, not
    /// checked against a standard; the maker of the part knows the k of their press.
    public static let defaultK = 0.44

    public struct Bend: Equatable, Sendable {
        /// The ends of the bend line, in the middle of the bend.
        public var from: SIMD2<Double>
        public var to: SIMD2<Double>
        /// How many degrees the wall is turned out of the sheet.
        public var angle: Double
        /// The inside radius of the bend.
        public var radius: Double
        /// True when the wall rises toward the viewer, who sees the inside of the bend; false when it goes away from the viewer, who
        /// sees the outside.
        public var raised: Bool
    }

    /// The edge of the blank, closed: the first point comes again at the end.
    public var outline: [SIMD2<Double>]
    /// The holes of the blank: a whole circle as it is, anything else as a closed line.
    public var holes: [CADDrawing.Stroke]
    public var bends: [Bend]
    public var thickness: Double
    public var k: Double

    /// The box round the blank.
    public var bounds: CADDrawing.Bounds {
        guard let first = outline.first else { return CADDrawing.Bounds(low: .zero, high: .zero) }
        return CADDrawing.Bounds(
            low: outline.dropFirst().reduce(first) { simd_min($0, $1) }, high: outline.dropFirst().reduce(first) { simd_max($0, $1) })
    }

    /// The size of the blank: the width and the height of its box.
    public var size: SIMD2<Double> { bounds.size }
}

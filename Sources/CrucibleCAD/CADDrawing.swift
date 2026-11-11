import Foundation
import simd

/// A part seen from some of its sides, as lines on paper: millimetres, x to the right and y up. The views are not placed
/// beside one another; each keeps the coordinates of its own projection.
public struct CADDrawing: Equatable, Sendable {
    /// The sides a part can be seen from. A part stands in its own frame with z up: the front looks along +y (the viewer is at
    /// -y), the top down, the left along +x (the viewer is at -x). `iso` looks from the front, the right and above.
    public enum Side: String, CaseIterable, Sendable {
        case front, back, top, bottom, left, right, iso

        /// What a drawing shows when nothing else is asked: the front, the top, the left and the isometric corner.
        public static let usual: [Side] = [.front, .top, .left, .iso]
    }

    /// One line of a view: a straight or curved edge as the points it passes through, or a whole circle, kept as it is so that
    /// a hole can be given its diameter.
    public enum Stroke: Equatable, Sendable {
        case line([SIMD2<Double>])
        case circle(centre: SIMD2<Double>, radius: Double)

        fileprivate var corners: (low: SIMD2<Double>, high: SIMD2<Double>)? {
            switch self {
            case .line(let points):
                guard let first = points.first else { return nil }
                return points.dropFirst().reduce((first, first)) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
            case .circle(let centre, let radius): return (centre - radius, centre + radius)
            }
        }
    }

    public struct Bounds: Equatable, Sendable {
        public var low: SIMD2<Double>
        public var high: SIMD2<Double>
        public var size: SIMD2<Double> { high - low }
    }

    /// A hole cut for a thread, as a view that looks into it shows it: the circle of the drill the thread is cut in, and the name
    /// of the thread, which a drawing writes in place of the diameter.
    public struct Tapped: Equatable, Sendable {
        public var centre: SIMD2<Double>
        public var radius: Double
        public var thread: String
    }

    public struct View: Equatable, Sendable {
        public var side: Side
        /// Edges that can be seen, drawn solid.
        public var visible: [Stroke]
        /// Where a round runs on into a flat face or another round without a sharp edge: seen, drawn thin.
        public var smooth: [Stroke]
        /// Edges behind the part, drawn dashed; the ones that lie along an edge seen are left out.
        public var hidden: [Stroke]
        /// The holes cut for a thread that this side looks straight into.
        public var threads: [Tapped] = []

        /// The box round what is seen.
        public var bounds: Bounds {
            let corners = visible.compactMap(\.corners)
            guard let first = corners.first else { return Bounds(low: .zero, high: .zero) }
            return Bounds(
                low: corners.dropFirst().reduce(first.low) { simd_min($0, $1.low) },
                high: corners.dropFirst().reduce(first.high) { simd_max($0, $1.high) })
        }
    }

    public var views: [View]
}

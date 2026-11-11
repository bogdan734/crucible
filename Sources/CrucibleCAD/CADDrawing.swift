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

    /// A round hole that stops short of the other side, or a cone that widens its mouth, as a view looking straight into it sees it:
    /// where its circle is, its radius, and how deep it runs from that circle to its floor, or for a cone to where it ends. A counterbore
    /// and the hole in its floor are one each. For a cone `angle` is the angle it includes, in degrees: a countersink, or an edge
    /// of a hole bevelled.
    public struct Bore: Equatable, Sendable {
        public var centre: SIMD2<Double>
        public var radius: Double
        public var depth: Double
        public var angle: Double? = nil
    }

    /// A piece of a circle that a view shows, a rounded corner or an edge rounded over, whose radius a drawing writes. `middle` is
    /// the direction of the middle of the piece from the centre, in degrees from the x axis, in (-180, 180]; `span` is how far the
    /// piece turns, in degrees, so that it runs from `middle - span / 2` to `middle + span / 2`.
    public struct Arc: Equatable, Sendable {
        public var centre: SIMD2<Double>
        public var radius: Double
        public var middle: Double
        public var span: Double

        /// The points where the piece stands furthest left, right, down and up, as far as it turns that way: the stroke is a run of points
        /// that can stop short of them.
        var extremes: [SIMD2<Double>] {
            [0.0, 90, 180, -90].compactMap { direction in
                var off = (direction - middle).truncatingRemainder(dividingBy: 360)
                if off > 180 { off -= 360 } else if off < -180 { off += 360 }
                guard abs(off) <= span / 2 else { return nil }
                return centre + radius * SIMD2(cos(direction * .pi / 180), sin(direction * .pi / 180))
            }
        }
    }

    /// Where a part of an assembly shows in a view: points on its seen edges, the middles of its longest strokes first, where the leader of
    /// its balloon may end. `item` numbers the part: its place in the list the drawing was made of, from 1, until the assembly gives it
    /// the number of its line in the bill.
    public struct Anchor: Equatable, Sendable {
        public var item: Int
        public var points: [SIMD2<Double>]

        public init(item: Int, points: [SIMD2<Double>]) {
            self.item = item
            self.points = points
        }
    }

    /// A section asked for: the part is cut across the line of sight of the view of `side` by a plane `at` mm along the axis it
    /// looks along (halfway through the part when nil), and the half between the plane and the viewer is taken away.
    public struct Section: Equatable, Sendable {
        public var side: Side
        public var at: Double?

        public init(side: Side, at: Double? = nil) {
            self.side = side
            self.at = at
        }
    }

    /// The face a section cuts, as the outlines it is hatched inside: the plane stands `at` mm along the axis the view looks along.
    /// A hole in the face is a loop inside another.
    public struct Cut: Equatable, Sendable {
        public var at: Double
        public var loops: [[SIMD2<Double>]]
        /// The part of an assembly each loop is a section of, counted from 0 as the parts come: all 0 for a part.
        public var owners: [Int]

        init(at: Double, loops: [[SIMD2<Double>]], owners: [Int]? = nil) {
            self.at = at
            self.loops = loops
            self.owners = owners ?? Array(repeating: 0, count: loops.count)
        }
    }

    /// Where the plane of a section stands in a view that looks along it: the line across the part, from one end to the other, and
    /// the way the section is looked at, a unit vector across the line.
    public struct CutLine: Equatable, Sendable {
        public var from: SIMD2<Double>
        public var to: SIMD2<Double>
        public var look: SIMD2<Double>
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
        /// The round holes that stop short that this side looks straight into.
        public var bores: [Bore] = []
        /// The seen edges that are pieces of a circle and turn a good deal: the roundings whose radius is written.
        public var arcs: [Arc] = []
        /// Set when this view is the section: the face the plane cuts. A section has no hidden edges.
        public var cut: Cut? = nil
        /// Set when this view looks along the plane of the section: where the plane stands.
        public var cutLine: CutLine? = nil
        /// Where each part of an assembly shows in the isometric view, and in the section where it shows a part the isometric view hides
        /// (or all of them, when the drawing has no isometric view); empty in the others and for a part.
        public var anchors: [Anchor] = []
        /// In the isometric view of an assembly drawn pulled apart: for each part that was moved, the line from where its middle stands
        /// in the assembly to where it stands now, drawn as a centre line. Empty in the other views and when no part was moved.
        public var trails: [[SIMD2<Double>]] = []
        /// The axis of each round part (a cylinder or a cone that goes half round or more) that this side sees from the side, as the two
        /// ends of a centre line a little beyond the ends of the round; rounds on one line share one. Empty in the isometric view and for
        /// a side that looks along every axis there is.
        public var axes: [[SIMD2<Double>]] = []

        /// The box round what is seen: the strokes, and the arcs out to their furthest points.
        public var bounds: Bounds {
            let corners = visible.compactMap(\.corners) + arcs.flatMap(\.extremes).map { (low: $0, high: $0) }
            guard let first = corners.first else { return Bounds(low: .zero, high: .zero) }
            return Bounds(
                low: corners.dropFirst().reduce(first.low) { simd_min($0, $1.low) },
                high: corners.dropFirst().reduce(first.high) { simd_max($0, $1.high) })
        }
    }

    /// One line of the list of parts an assembly's sheet carries: parts of one shape in one material are one line.
    public struct BillLine: Equatable, Sendable {
        public var name: String
        public var count: Int
        public var material: String?
        /// Kilograms, of one; nil when the part is made of nothing the study knows, since then it cannot be weighed.
        public var mass: Double?

        public init(name: String, count: Int, material: String? = nil, mass: Double? = nil) {
            self.name = name
            self.count = count
            self.material = material
            self.mass = mass
        }
    }

    public var views: [View]
    /// The parts of an assembly, in the order they are numbered; empty for the drawing of one part.
    public var bill: [BillLine] = []
    /// The volume of the part in mm³ as FreeCAD measured it; nil for a drawing made by hand.
    public var volume: Double? = nil
    /// What the part is made of, when it is told: with the volume it gives the mass the title block writes.
    public var material: CADMaterial? = nil
}

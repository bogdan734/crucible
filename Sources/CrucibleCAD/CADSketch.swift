import Foundation

/// A drawing on a plane: lines and circles tied together by constraints (FreeCAD's Sketcher solves them).
public struct CADSketch: Codable, Equatable, Sendable {
    public enum Plane: String, Codable, Sendable {
        /// Normal +Z; sketch x is world X, sketch y is world Y.
        case xy
        /// Normal -Y; sketch x is world X, sketch y is world Z.
        case xz
        /// Normal +X; sketch x is world Y, sketch y is world Z.
        case yz
    }

    public struct Element: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case line, circle, arc }
        public var kind: Kind
        /// A line has two points, a circle one (its centre), an arc three: its centre, its start and its end.
        public var points: [[CADValue]]
        public var radius: CADValue?
        /// Construction geometry helps constraints and never becomes part of the solid.
        public var construction: Bool

        public init(kind: Kind, points: [[CADValue]], radius: CADValue? = nil, construction: Bool = false) {
            self.kind = kind
            self.points = points
            self.radius = radius
            self.construction = construction
        }

        /// `construction` may be left out of a written sketch.
        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            kind = try values.decode(Kind.self, forKey: .kind)
            points = try values.decode([[CADValue]].self, forKey: .points)
            radius = try values.decodeIfPresent(CADValue.self, forKey: .radius)
            construction = try values.decodeIfPresent(Bool.self, forKey: .construction) ?? false
        }

        public static func line(_ from: [CADValue], _ to: [CADValue], construction: Bool = false) -> Element {
            Element(kind: .line, points: [from, to], construction: construction)
        }

        public static func circle(center: [CADValue], radius: CADValue) -> Element {
            Element(kind: .circle, points: [center], radius: radius)
        }

        /// The arc about `center` that runs counter-clockwise from `start` to `end`; its radius is the distance from the centre to
        /// the start, and the end is wherever the line from the centre through it meets the circle.
        public static func arc(center: [CADValue], start: [CADValue], end: [CADValue], construction: Bool = false) -> Element {
            Element(kind: .arc, points: [center, start, end], construction: construction)
        }
    }

    /// A point of an element: `element` is an index into `elements`, or -1 for the sketch origin.
    public struct Ref: Codable, Hashable, Sendable {
        /// 0 is the whole element, 1 the start of a line or an arc, 2 its end, 3 the centre of a circle or an arc.
        public var point: Int
        public var element: Int

        public init(_ element: Int, _ point: Int = 0) {
            self.element = element
            self.point = point
        }
    }

    public struct Constraint: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case coincident, horizontal, vertical, parallel, perpendicular, equal, tangent
            /// Length of a line, or distance between two points.
            case distance, distanceX, distanceY
            case radius, diameter
        }
        public var kind: Kind
        public var first: Ref?
        public var second: Ref?
        public var value: CADValue?

        public init(_ kind: Kind, _ first: Ref? = nil, _ second: Ref? = nil, value: CADValue? = nil) {
            self.kind = kind
            self.first = first
            self.second = second
            self.value = value
        }
    }

    public var plane: Plane
    /// Distance of the sketch plane from the origin along its normal, millimetres.
    public var offset: CADValue
    public var elements: [Element]
    public var constraints: [Constraint]

    public init(plane: Plane = .xy, offset: CADValue = 0, elements: [Element], constraints: [Constraint] = []) {
        self.plane = plane
        self.offset = offset
        self.elements = elements
        self.constraints = constraints
    }

    /// `plane`, `offset` and `constraints` may be left out of a written sketch.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        plane = try values.decodeIfPresent(Plane.self, forKey: .plane) ?? .xy
        offset = try values.decodeIfPresent(CADValue.self, forKey: .offset) ?? 0
        elements = try values.decode([Element].self, forKey: .elements)
        constraints = try values.decodeIfPresent([Constraint].self, forKey: .constraints) ?? []
    }

    /// A rectangle `width` by `height` with its corner at `at`, fully dimensioned: four lines, joined, square.
    public static func rectangle(
        width: CADValue, height: CADValue, at: [CADValue] = [0, 0], plane: Plane = .xy, offset: CADValue = 0
    ) -> CADSketch {
        var constraints: [Constraint] = [
            .init(.coincident, .init(0, 2), .init(1, 1)), .init(.coincident, .init(1, 2), .init(2, 1)),
            .init(.coincident, .init(2, 2), .init(3, 1)), .init(.coincident, .init(3, 2), .init(0, 1)),
            .init(.horizontal, .init(0)), .init(.horizontal, .init(2)), .init(.vertical, .init(1)), .init(.vertical, .init(3)),
        ]
        // The corner comes before the two sizes: the sizes stay last, so a sketch that loses its last constraint loses a size.
        constraints +=
            at == [0, 0]
            ? [.init(.coincident, .init(0, 1), .init(-1, 1))]
            : [.init(.distanceX, .init(0, 1), value: at[0]), .init(.distanceY, .init(0, 1), value: at[1])]
        constraints += [.init(.distance, .init(0), value: width), .init(.distance, .init(1), value: height)]
        return CADSketch(
            plane: plane, offset: offset,
            elements: [
                .line([0, 0], [20, 0]), .line([20, 0], [20, 10]), .line([20, 10], [0, 10]), .line([0, 10], [0, 0]),
            ],
            constraints: constraints)
    }

    /// A slot, a bar with round ends: `length` over all and `width` across, the lower left corner of its box at `at`. Its two flat
    /// sides run along x, and each end is an arc of half the width that touches both; the size and the place are all given.
    public static func slot(length: CADValue, width: CADValue, at: [CADValue] = [0, 0], plane: Plane = .xy, offset: CADValue = 0) -> CADSketch {
        let radius = width.halved
        let constraints: [Constraint] = [
            .init(.tangent, .init(0, 2), .init(1, 1)), .init(.tangent, .init(1, 2), .init(2, 1)),
            .init(.tangent, .init(2, 2), .init(3, 1)), .init(.tangent, .init(3, 2), .init(0, 1)),
            .init(.horizontal, .init(0)), .init(.horizontal, .init(2)), .init(.radius, .init(1), value: radius),
            .init(.distanceX, .init(3, 3), .init(1, 3), value: length.minus(width)),
            .init(.distanceX, .init(3, 3), value: at[0].plus(radius)), .init(.distanceY, .init(3, 3), value: at[1].plus(radius)),
        ]
        // The same slot whatever the size, 30 by 10 at the origin: the solver moves it where it belongs.
        return CADSketch(
            plane: plane, offset: offset,
            elements: [
                .line([5, 0], [25, 0]), .arc(center: [25, 5], start: [25, 0], end: [25, 10]),
                .line([25, 10], [5, 10]), .arc(center: [5, 5], start: [5, 10], end: [5, 0]),
            ],
            constraints: constraints)
    }

    /// A rectangle `width` by `height` with all four corners rounded to `radius`, the lower left corner of its box at `at`: four
    /// flat sides, each ending in a quarter arc that touches it and the next side. The size, the corners and the place are all
    /// given; `radius` must be less than half of the smaller side.
    public static func roundedRectangle(
        width: CADValue, height: CADValue, radius: CADValue, at: [CADValue] = [0, 0], plane: Plane = .xy, offset: CADValue = 0
    ) -> CADSketch {
        // Round the outline from the bottom side counter-clockwise: a side, the arc at its far end, the next side, and so on.
        let joints = (0..<8).map { Constraint(.tangent, .init($0, 2), .init(($0 + 1) % 8, 1)) }
        let straight: [Constraint] = [.init(.horizontal, .init(0)), .init(.horizontal, .init(4)), .init(.vertical, .init(2)), .init(.vertical, .init(6))]
        let corners = [1, 3, 5, 7].map { Constraint(.radius, .init($0), value: radius) }
        // The sizes are those between the centres of the corners: the sides are shorter than the box by two radii.
        let sized: [Constraint] = [
            .init(.distanceX, .init(7, 3), .init(1, 3), value: width.minus(radius.plus(radius))),
            .init(.distanceY, .init(1, 3), .init(3, 3), value: height.minus(radius.plus(radius))),
            .init(.distanceX, .init(7, 3), value: at[0].plus(radius)), .init(.distanceY, .init(7, 3), value: at[1].plus(radius)),
        ]
        // The same outline whatever the size, 40 by 30 with corners of 5 at the origin: the solver moves it where it belongs.
        return CADSketch(
            plane: plane, offset: offset,
            elements: [
                .line([5, 0], [35, 0]), .arc(center: [35, 5], start: [35, 0], end: [40, 5]),
                .line([40, 5], [40, 25]), .arc(center: [35, 25], start: [40, 25], end: [35, 30]),
                .line([35, 30], [5, 30]), .arc(center: [5, 25], start: [5, 30], end: [0, 25]),
                .line([0, 25], [0, 5]), .arc(center: [5, 5], start: [0, 5], end: [5, 0]),
            ],
            constraints: joints + straight + corners + sized)
    }

    /// A circle of `radius` with its centre at `at`.
    public static func circle(radius: CADValue, at: [CADValue] = [0, 0], plane: Plane = .xy, offset: CADValue = 0) -> CADSketch {
        CADSketch(
            plane: plane, offset: offset, elements: [.circle(center: [0, 0], radius: 10)],
            constraints: [.init(.radius, .init(0), value: radius), .init(.distanceX, .init(0, 3), value: at[0]), .init(.distanceY, .init(0, 3), value: at[1])])
    }

    /// A closed outline through `points`, each fixed where it is given.
    public static func polygon(_ points: [[CADValue]], plane: Plane = .xy, offset: CADValue = 0) -> CADSketch {
        let count = points.count
        // The lines start where the points are; a point given as a formula starts on a circle, so that it has somewhere to move from.
        let start = (0..<count).map { index -> [CADValue] in
            if case .number = points[index][0], case .number = points[index][1] { return points[index] }
            let turn = 2 * Double.pi * Double(index) / Double(count)
            return [.number(10 * cos(turn)), .number(10 * sin(turn))]
        }
        let elements = (0..<count).map { Element.line(start[$0], start[($0 + 1) % count]) }
        let joints = (0..<count).map { Constraint(.coincident, .init($0, 2), .init(($0 + 1) % count, 1)) }
        let fixed = (0..<count).flatMap { [Constraint(.distanceX, .init($0, 1), value: points[$0][0]), Constraint(.distanceY, .init($0, 1), value: points[$0][1])] }
        return CADSketch(plane: plane, offset: offset, elements: elements, constraints: joints + fixed)
    }
}

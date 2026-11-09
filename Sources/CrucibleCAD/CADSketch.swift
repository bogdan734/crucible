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
        public enum Kind: String, Codable, Sendable { case line, circle }
        public var kind: Kind
        /// A line has two points, a circle one (its centre).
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

        public static func line(_ from: [CADValue], _ to: [CADValue], construction: Bool = false) -> Element {
            Element(kind: .line, points: [from, to], construction: construction)
        }

        public static func circle(center: [CADValue], radius: CADValue) -> Element {
            Element(kind: .circle, points: [center], radius: radius)
        }
    }

    /// A point of an element: `element` is an index into `elements`, or -1 for the sketch origin.
    public struct Ref: Codable, Equatable, Sendable {
        /// 0 is the whole element, 1 the start of a line, 2 its end, 3 a circle's centre.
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

    /// A rectangle from the origin, fully dimensioned: four lines, joined, square, `width` by `height`.
    public static func rectangle(width: CADValue, height: CADValue, plane: Plane = .xy) -> CADSketch {
        CADSketch(
            plane: plane,
            elements: [
                .line([0, 0], [20, 0]), .line([20, 0], [20, 10]), .line([20, 10], [0, 10]), .line([0, 10], [0, 0]),
            ],
            constraints: [
                .init(.coincident, .init(0, 2), .init(1, 1)), .init(.coincident, .init(1, 2), .init(2, 1)),
                .init(.coincident, .init(2, 2), .init(3, 1)), .init(.coincident, .init(3, 2), .init(0, 1)),
                .init(.horizontal, .init(0)), .init(.horizontal, .init(2)), .init(.vertical, .init(1)), .init(.vertical, .init(3)),
                .init(.coincident, .init(0, 1), .init(-1, 1)),
                .init(.distance, .init(0), value: width), .init(.distance, .init(1), value: height),
            ])
    }
}

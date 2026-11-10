import Foundation

/// A constraint between two parts of an assembly. Each end names its part and what it holds: a flat face by the way it
/// looks in the part's own frame (`top`, `bottom`, `left`, `right`, `front`, `back`, or `+x` to `-z`), or a hole or shaft by
/// its axis (`x`, `y`, `z`). Where a part has several, `near` (a point in the part's frame, millimetres) or `radius` picks one.
public struct CADMate: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// The second part keeps the pose it has now relative to the first.
        case fixed
        /// Two faces lie against each other (flat faces on one plane, with `flush`).
        case coincident
        /// A hole and a shaft share one axis.
        case concentric
        /// Two faces are `value` millimetres apart, measured along the first face's outward normal.
        case distance
        /// Two faces are `value` degrees from lying flat against each other (90 is a right angle).
        case angle
    }

    public struct End: Codable, Equatable, Sendable {
        public var part: String
        public var face: String?
        public var axis: String?
        public var near: [Double]?
        public var radius: Double?

        public init(part: String, face: String? = nil, axis: String? = nil, near: [Double]? = nil, radius: Double? = nil) {
            self.part = part
            self.face = face
            self.axis = axis
            self.near = near
            self.radius = radius
        }

        var holdsSomething: Bool { face != nil || axis != nil }
    }

    public static let facings = ["top", "bottom", "left", "right", "front", "back", "+x", "-x", "+y", "-y", "+z", "-z"]
    public static let axes = ["x", "y", "z"]

    public var kind: Kind
    public var a: End
    public var b: End
    /// Millimetres for `distance`, degrees for `angle`.
    public var value: Double?
    /// The faces look the same way instead of facing each other (`coincident`, `distance`).
    public var flush: Bool?

    public init(_ kind: Kind, _ a: End, _ b: End, value: Double? = nil, flush: Bool? = nil) {
        self.kind = kind
        self.a = a
        self.b = b
        self.value = value
        self.flush = flush
    }

    /// What is wrong with the mate before any solver sees it; nil when it can be tried.
    public func problem() -> String? {
        if a.part == b.part { return "\(kind.rawValue) joins \(a.part) to itself; name two parts" }
        for (name, end) in [("a", a), ("b", b)] {
            if let problem = Self.problem(of: end, kind: kind) { return "\(name): \(problem)" }
        }
        switch kind {
        case .fixed:
            if value != nil || flush != nil { return "a fixed mate takes no value and no flush" }
        case .coincident:
            if value != nil { return "coincident takes no value; use distance to leave a gap" }
        case .concentric:
            if value != nil || flush != nil { return "concentric takes no value and no flush" }
        case .distance:
            if value == nil { return "distance needs its value in mm" }
        case .angle:
            if value == nil { return "angle needs its value in degrees" }
            if flush != nil { return "angle takes no flush" }
        }
        return nil
    }

    private static func problem(of end: End, kind: Kind) -> String? {
        if end.face != nil && end.axis != nil { return "hold a face or an axis, not both" }
        if let near = end.near, near.count != 3 || near.contains(where: { !$0.isFinite }) { return "near must be a point [x, y, z] in mm" }
        if let radius = end.radius, !(radius > 0 && radius.isFinite) { return "radius must be a positive length in mm" }
        switch kind {
        case .fixed:
            return end.holdsSomething || end.near != nil || end.radius != nil ? "a fixed mate holds the parts as they are now; it takes no face or axis" : nil
        case .concentric:
            guard let axis = end.axis else { return "a concentric mate holds on an axis, like {\"axis\": \"z\"}" }
            return axes.contains(axis) ? nil : "axis must be one of \(axes.joined(separator: ", "))"
        case .coincident, .distance, .angle:
            guard let face = end.face else { return "\(kind.rawValue) holds on a flat face, like {\"face\": \"top\"}" }
            if end.radius != nil { return "radius picks a hole or shaft; a face is picked with near" }
            return facings.contains(face) ? nil : "face must be one of \(facings.joined(separator: ", "))"
        }
    }
}

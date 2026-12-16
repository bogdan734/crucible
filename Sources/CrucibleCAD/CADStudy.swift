import Foundation
import simd

/// A place on a part, named as an end of a mate is: a flat face by the way it looks in the part's own frame (`top`, `bottom`,
/// `left`, `right`, `front`, `back`, or `+x` to `-z`), or a hole or shaft by its axis (`x`, `y`, `z`; every face of it).
/// Where a part has several, `near` (a point in the part's frame, millimetres) or `radius` picks one.
public struct CADRegion: Codable, Equatable, Sendable {
    public var face: String?
    public var axis: String?
    public var near: [Double]?
    public var radius: Double?

    public init(face: String? = nil, axis: String? = nil, near: [Double]? = nil, radius: Double? = nil) {
        self.face = face
        self.axis = axis
        self.near = near
        self.radius = radius
    }

    /// What is wrong with the region before the engine looks for it; nil when it can be tried.
    public func problem() -> String? {
        if face != nil && axis != nil { return "name a face or an axis, not both" }
        if let near, near.count != 3 || near.contains(where: { !$0.isFinite }) { return "near must be a point [x, y, z] in mm" }
        if let radius, !(radius > 0 && radius.isFinite) { return "radius must be a positive length in mm" }
        if let face {
            if radius != nil { return "radius picks a hole or shaft; a face is picked with near" }
            return CADMate.facings.contains(face) ? nil : "face must be one of \(CADMate.facings.joined(separator: ", "))"
        }
        if let axis { return CADMate.axes.contains(axis) ? nil : "axis must be one of \(CADMate.axes.joined(separator: ", "))" }
        return "name a face or an axis, like {\"face\": \"top\"}"
    }
}

/// What pushes on a region: a force spread over it, a pressure, or a displacement that moves it.
public struct CADLoad: Codable, Equatable, Sendable {
    public var region: CADRegion
    /// [fx, fy, fz] in newtons, in the part's frame.
    public var force: [Double]?
    /// Megapascals, positive pressing into the face.
    public var pressure: Double?
    /// [dx, dy, dz] in millimetres, in the part's frame: the region is moved by exactly this much, all three ways, however much force
    /// that takes. How a part is pressed into another one, which a force alone cannot do before they touch.
    public var displacement: [Double]?
    /// A load that stays while the others cycle: a weight, a preload, a pressure that does not change. A fatigue study puts it in the
    /// mean; any other study takes it like the rest.
    public var steady: Bool

    public init(region: CADRegion, force: [Double]? = nil, pressure: Double? = nil, displacement: [Double]? = nil, steady: Bool = false) {
        self.region = region
        self.force = force
        self.pressure = pressure
        self.displacement = displacement
        self.steady = steady
    }

    public func problem() -> String? {
        if let problem = region.problem() { return problem }
        if let displacement {
            if force != nil || pressure != nil { return "a load is a force, a pressure or a displacement, only one" }
            guard displacement.count == 3, displacement.allSatisfy(\.isFinite) else { return "displacement must be [dx, dy, dz] in mm" }
            return displacement.allSatisfy({ $0 == 0 }) ? "the displacement has no size" : nil
        }
        switch (force, pressure) {
        case (nil, nil): return "a load needs a force or a pressure"
        case (.some, .some): return "a load is a force or a pressure, not both"
        case (let force?, nil):
            guard force.count == 3, force.allSatisfy(\.isFinite) else { return "force must be [fx, fy, fz] in N" }
            return force.allSatisfy({ $0 == 0 }) ? "the force has no size" : nil
        case (nil, let pressure?):
            guard pressure.isFinite else { return "pressure must be a finite number of MPa" }
            return pressure == 0 ? "the pressure has no size" : nil
        }
    }
}

/// One part held somewhere and pushed somewhere else.
public struct CADStudy: Equatable, Sendable {
    /// The standard acceleration of gravity, m/s² (3rd CGPM, 1901).
    public static let standardGravity = 9.80665

    public var material: CADMaterial
    /// Regions that hold the part still.
    public var supports: [CADRegion]
    public var loads: [CADLoad]
    /// The acceleration of gravity in the part's own frame, m/s²; the part's weight is a load of its own. Nil for none.
    public var gravity: SIMD3<Double>?
    /// Nil keeps the material elastic past its yield strength. A number lets it flow there: the stress then rises by that many pascals
    /// for each unit of plastic strain, 0 for a material that does not harden.
    public var hardening: Double?
    /// The longest edge of a mesh element, millimetres; nil lets the engine choose from the size of the part.
    public var meshSize: Double?
    /// Solved with the part's turning and stretching as large as they come (CalculiX's NLGEOM): the loads keep their direction while
    /// the part bends away under them. Off, the part is solved as if it hardly moved, right while its deflections are small.
    public var largeDeflection: Bool
    /// Asks for the stress at every node of the mesh in a file, `CADStress.fieldFile`, to colour the part by. Off, the answer is the
    /// peaks and the safety factors alone.
    public var plot = false

    public init(
        material: CADMaterial, supports: [CADRegion], loads: [CADLoad], gravity: SIMD3<Double>? = nil, hardening: Double? = nil, meshSize: Double? = nil,
        largeDeflection: Bool = false
    ) {
        self.material = material
        self.supports = supports
        self.loads = loads
        self.gravity = gravity
        self.hardening = hardening
        self.meshSize = meshSize
        self.largeDeflection = largeDeflection
    }

    /// What is wrong with the study before any solver sees it; nil when it can be tried.
    public func problem() -> String? {
        if let problem = material.problem() { return problem }
        if supports.isEmpty { return "a study needs at least one support: a face that holds the part still" }
        if loads.isEmpty && gravity == nil { return "a study needs at least one load: a force or a pressure on a face, or gravity" }
        if let gravity, let problem = Self.problem(ofGravity: gravity) { return problem }
        if let hardening, !(hardening >= 0 && hardening.isFinite) { return "hardening must be 0 or more pascals per unit of plastic strain" }
        for (index, support) in supports.enumerated() {
            if let problem = support.problem() { return "support \(index + 1): \(problem)" }
        }
        for (index, load) in loads.enumerated() {
            if let problem = load.problem() { return "load \(index + 1): \(problem)" }
        }
        if let meshSize, !(meshSize > 0 && meshSize.isFinite) { return "mesh size must be a positive length in mm" }
        return nil
    }

    /// What is wrong with a gravity of a study; nil when it is one.
    static func problem(ofGravity gravity: SIMD3<Double>) -> String? {
        gravity.x.isFinite && gravity.y.isFinite && gravity.z.isFinite && gravity != .zero
            ? nil : "gravity must be a vector of finite numbers in m/s2, other than 0"
    }
}

/// What a study found, in the part's own frame.
public struct CADStress: Equatable, Sendable {
    /// Whether the part holds: under its yield strength everywhere; over it only at a support, where a rigid support makes the number
    /// a figure of the mesh; or over it away from the supports as well.
    public enum Verdict: Equatable, Sendable {
        case holds, yieldsOnlyAtASupport, yields
    }

    /// The largest von Mises stress at any node of the mesh, Pa, and where it is, metres. At a support or a sharp inner corner
    /// it is a number of the mesh as much as of the part: it grows as the mesh is made finer.
    public var maxVonMises: Double
    public var vonMisesAt: SIMD3<Double>
    /// How far that node is from the nearest support, metres. A support holds the edges of its face stiffly, so a peak that sits
    /// within an element or two of one is a stress of the support more than of the part: read it as a floor, not a figure.
    public var vonMisesFromSupport: Double
    /// The largest von Mises stress among the nodes at least two element sizes from every support, Pa, and where it is, metres:
    /// the figure that does not depend on how a support is idealized. It is the peak itself when the peak is that far from a support,
    /// and when no node is.
    public var maxVonMisesAway: Double
    public var vonMisesAwayAt: SIMD3<Double>
    /// How far the most moved node goes, metres; where it stood (metres) and which way it went.
    public var maxDisplacement: Double
    public var displacementAt: SIMD3<Double>
    public var displacement: SIMD3<Double>
    /// Yield strength over `maxVonMises`; below 1 the material yields somewhere.
    public var safetyFactor: Double
    /// Yield strength over `maxVonMisesAway`.
    public var safetyFactorAway: Double
    /// The largest plastic strain, when the study lets the material flow, and where, metres: what stays once the loads are off.
    public var maxPlasticStrain: Double = 0
    public var plasticStrainAt: SIMD3<Double> = .zero
    /// Cubic metres and kilograms of the whole part.
    public var volume: Double
    public var mass: Double
    public var nodes: Int
    public var elements: Int
    /// The element size the mesh was made with, millimetres.
    public var meshSize: Double
    public var seconds: Double
    /// The stress at each node of the mesh, when the study asked for it (`CADStudy.plot`): rows of x, y, z (millimetres) and von Mises
    /// stress (megapascals), read by `CADStressField(file:)`.
    public var fieldFile: URL?

    public var verdict: Verdict { safetyFactor >= 1 ? .holds : (safetyFactorAway >= 1 ? .yieldsOnlyAtASupport : .yields) }
}

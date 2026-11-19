import Foundation
import simd

/// Two parts of an assembly that touch without being bonded: the loads press them together, the faces that meet carry pressure between
/// them, and with a friction coefficient shear too.
public struct CADContact: Equatable, Sendable {
    /// The names of the two parts. The first is the one measured: its faces carry the pressure that is read.
    public var between: [String]
    /// The coefficient of friction between them; nil for none.
    public var friction: Double?
    /// How far, in millimetres, a face of one part may stand from a face of the other and still be in contact with it.
    public var gap: Double

    public init(between: [String], friction: Double? = nil, gap: Double = 0.05) {
        self.between = between
        self.friction = friction
        self.gap = gap
    }

    /// What is wrong with the contact among the parts named `parts`; nil when it can be tried.
    public func problem(parts: [String]) -> String? {
        guard between.count == 2, between[0] != between[1], between.allSatisfy(parts.contains) else {
            return "between must name two different parts of the assembly; the parts are \(parts.joined(separator: ", "))"
        }
        if let friction, !(friction >= 0 && friction.isFinite) { return "friction must be 0 or more" }
        if !(gap > 0 && gap.isFinite) { return "gap must be a positive length in mm" }
        return nil
    }
}

/// Parts that touch, pressed together by the loads and held where the supports say, each of its own material.
public struct CADContactStudy: Equatable, Sendable {
    public var materials: [String: CADMaterial]
    public var contacts: [CADContact]
    public var supports: [CADPartRegion]
    /// What presses the parts together: a displacement moves a face by a vector. A force on a part that nothing but its contacts hold
    /// would leave it free to fly off before they meet, so its face is moved along the force until it bears it (`press`).
    public var loads: [CADPartLoad]
    /// The longest edge of a mesh element, millimetres; nil lets the engine choose.
    public var meshSize: Double?
    /// The element size around the nearest points of each contact, millimetres. The pressure at a curved contact is read on a patch much
    /// smaller than the parts: its radius wants three or more elements. Nil leaves the contact the mesh's size.
    public var fineSize: Double?
    /// Nil presses the parts with the loads at their full size, once. A number lets the loads rise in that many equal steps and reads the
    /// force on the face that the first displacement load moves at each one: the force against the way, which a strike's energy is
    /// counted from.
    public var increments: Int?

    public init(
        materials: [String: CADMaterial], contacts: [CADContact], supports: [CADPartRegion], loads: [CADPartLoad], meshSize: Double? = nil, fineSize: Double? = nil,
        increments: Int? = nil
    ) {
        self.materials = materials
        self.contacts = contacts
        self.supports = supports
        self.loads = loads
        self.meshSize = meshSize
        self.fineSize = fineSize
        self.increments = increments
    }

    /// What is wrong with the study of the parts named `parts` before a solver sees it; nil when it can be tried.
    public func problem(parts: [String]) -> String? {
        for part in parts where materials[part] == nil { return "part \(part) has no material" }
        for part in parts {
            if let problem = materials[part]?.problem() { return "\(part): \(problem)" }
        }
        if contacts.isEmpty { return "a contact study needs at least one contact: two parts that touch" }
        if supports.isEmpty { return "a study needs at least one support: a face of a part that holds it still" }
        if loads.isEmpty { return "a study needs at least one load: a face of a part moved toward the other" }
        for (index, contact) in contacts.enumerated() {
            if let problem = contact.problem(parts: parts) { return "contact \(index + 1): \(problem)" }
        }
        for (index, support) in supports.enumerated() {
            if !parts.contains(support.part) { return "support \(index + 1): \(support.part) is no part of the assembly; the parts are \(parts.joined(separator: ", "))" }
            if let problem = support.region.problem() { return "support \(index + 1): \(problem)" }
        }
        for (index, load) in loads.enumerated() {
            if !parts.contains(load.part) { return "load \(index + 1): \(load.part) is no part of the assembly; the parts are \(parts.joined(separator: ", "))" }
            if let problem = load.load.problem() { return "load \(index + 1): \(problem)" }
        }
        let held = Set(supports.map(\.part) + loads.filter { $0.load.displacement != nil }.map(\.part))
        if let free = loads.first(where: { $0.load.force != nil && !held.contains($0.part) }) {
            if !contacts.contains(where: { $0.between.contains(free.part) }) {
                return "\(free.part) is held by nothing: a force on it needs a support of the part or a contact to press it against"
            }
            if loads.count > 1 {
                return "\(free.part) is held by nothing but its contacts: a force on it is borne by moving its face along it, so it must be the study's one load"
            }
        }
        if let meshSize, !(meshSize > 0 && meshSize.isFinite) { return "mesh size must be a positive length in mm" }
        if let fineSize, !(fineSize > 0 && fineSize.isFinite) { return "fine size must be a positive length in mm" }
        if let increments {
            if !(2...100).contains(increments) { return "increments must be from 2 to 100" }
            if !loads.contains(where: { $0.load.displacement != nil }) { return "increments read the force on a face a load moves: a load must move one" }
        }
        return nil
    }

    /// The study's one load when it is a force on a part that nothing but its contacts hold: the face it is on is moved along it, as a
    /// press's platen would, until the force against the face is the force asked.
    var press: CADPartLoad? {
        guard loads.count == 1, loads[0].load.force != nil, !supports.contains(where: { $0.part == loads[0].part }) else { return nil }
        return loads[0]
    }
}

/// What a contact study found, in the assembly's frame.
public struct CADContactResult: Equatable, Sendable {
    public struct Contact: Equatable, Sendable {
        /// The names of the two parts.
        public var between: [String]
        /// Newtons pressing the parts together, and sliding one on the other along their faces.
        public var normalForce: Double
        public var shearForce: Double
        /// Square metres of the first part's faces in contact.
        public var area: Double
        /// The largest pressure at a node of the first part, Pa, and where, metres.
        public var maxPressure: Double
        public var pressureAt: SIMD3<Double>
        /// Metres: how far the nearest faces of the two parts stood from each other before the loads came on.
        public var clearance: Double = 0

        /// Metres: the radius of the circle with the area of the contact, the patch's size for a ball on a plate.
        public var radius: Double { (area / .pi).squareRoot() }
    }

    /// The loads at one step of their rise, when the study asked for increments.
    public struct Step: Equatable, Sendable {
        /// How much of the loads is on, from 0 to 1.
        public var fraction: Double
        /// Newtons: the force on the faces that the first displacement load moves, in the assembly's frame.
        public var pushed: SIMD3<Double>
        /// Of the first contact: square metres of the first part's faces in contact and the newtons pressing them together.
        public var area: Double
        public var normalForce: Double
    }

    public var contacts: [Contact]
    /// One for each increment, in order; none when the study asked for none.
    public var steps: [Step] = []
    /// Newtons on the faces the first displacement load moves, all loads on, in the assembly's frame; nil when no load moves a face.
    public var pushed: SIMD3<Double>?
    /// When a force pressed a part that nothing but its contacts hold: metres its face was moved along the force to bear it.
    public var travel: SIMD3<Double>?
    public var nodes: Int
    public var elements: Int
    /// The element size the mesh was made with, millimetres.
    public var meshSize: Double
    public var seconds: Double
}

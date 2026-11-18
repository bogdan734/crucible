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
    /// What presses the parts together. A force on a part that only touches another leaves it free to fly off before they meet, so the
    /// pressing is a displacement: a face moved by a vector.
    public var loads: [CADPartLoad]
    /// The longest edge of a mesh element, millimetres; nil lets the engine choose.
    public var meshSize: Double?
    /// The element size around the nearest points of each contact, millimetres. The pressure at a curved contact is read on a patch much
    /// smaller than the parts: its radius wants three or more elements. Nil leaves the contact the mesh's size.
    public var fineSize: Double?

    public init(
        materials: [String: CADMaterial], contacts: [CADContact], supports: [CADPartRegion], loads: [CADPartLoad], meshSize: Double? = nil, fineSize: Double? = nil
    ) {
        self.materials = materials
        self.contacts = contacts
        self.supports = supports
        self.loads = loads
        self.meshSize = meshSize
        self.fineSize = fineSize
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
        if let meshSize, !(meshSize > 0 && meshSize.isFinite) { return "mesh size must be a positive length in mm" }
        if let fineSize, !(fineSize > 0 && fineSize.isFinite) { return "fine size must be a positive length in mm" }
        return nil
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

        /// Metres: the radius of the circle with the area of the contact, the patch's size for a ball on a plate.
        public var radius: Double { (area / .pi).squareRoot() }
    }

    public var contacts: [Contact]
    public var nodes: Int
    public var elements: Int
    /// The element size the mesh was made with, millimetres.
    public var meshSize: Double
    public var seconds: Double
}

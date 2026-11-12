import Foundation

/// A screw of an assembly and how it is tightened: the part that is the screw, its thread and class, a torque or a preload, the way
/// it is done, the friction it is done against, and how much its joint settles. SI units.
public struct CADScrew: Equatable, Sendable {
    public var part: String
    /// m.
    public var diameter: Double
    /// m; nil for the ISO coarse pitch.
    public var pitch: Double?
    public var grade: String
    /// N·m, or N of preload: one of the two.
    public var torque: Double?
    public var preload: Double?
    public var method: CADBoltRules.Method
    public var threadFriction: Double
    public var headFriction: Double
    /// m the joint's interfaces settle by once tightened, 8 µm unless said (VDI 2230: 3 to 11 µm by roughness and interfaces).
    public var settling: Double

    public init(
        part: String, diameter: Double, pitch: Double? = nil, grade: String = "8.8", torque: Double? = nil, preload: Double? = nil,
        method: CADBoltRules.Method = .torque, threadFriction: Double = 0.12, headFriction: Double = 0.12, settling: Double = 8e-6
    ) {
        self.part = part
        self.diameter = diameter
        self.pitch = pitch
        self.grade = grade
        self.torque = torque
        self.preload = preload
        self.method = method
        self.threadFriction = threadFriction
        self.headFriction = headFriction
        self.settling = settling
    }

    /// m: the given pitch, else the coarse one.
    public var threadPitch: Double? { pitch ?? CADBoltRules.coarsePitch(diameter: diameter) }

    /// N: the largest preload the method gives, from the torque at the friction given (the low end of what it scatters by), or the
    /// preload given.
    public var largestPreload: Double? {
        if let preload { return preload }
        guard let torque, let pitch = threadPitch else { return nil }
        return CADBoltRules.preload(
            torque: torque, diameter: diameter, pitch: pitch, threadFriction: threadFriction, headFriction: headFriction,
            bearingDiameter: CADBoltRules.bearingDiameter(diameter: diameter))
    }

    /// N: the least preload the method may give, the largest over its scatter.
    public var leastPreload: Double? { largestPreload.map { $0 / method.scatter } }

    /// What is wrong with the screw before a solver sees it; nil when it can be used.
    public func problem() -> String? {
        if !(diameter > 0 && diameter.isFinite) { return "its diameter must be a positive length" }
        if threadPitch == nil { return String(format: "M%g has no coarse pitch here: give its pitch", diameter * 1000) }
        if CADBoltRules.grade(grade) == nil { return "its class must be one of \(CADBoltRules.grades.map(\.name).joined(separator: ", "))" }
        if (torque == nil) == (preload == nil) { return "give either a torque or a preload" }
        if let torque, !(torque > 0 && torque.isFinite) { return "its torque must be above 0" }
        if let preload, !(preload > 0 && preload.isFinite) { return "its preload must be above 0" }
        if !((0..<0.5).contains(threadFriction) && (0..<0.5).contains(headFriction)) { return "its friction must be 0 to 0.5" }
        if !(settling >= 0 && settling < 1e-3) { return "its settling must be 0 to 1 mm" }
        return nil
    }
}

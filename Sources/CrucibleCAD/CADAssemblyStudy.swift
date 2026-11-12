import Foundation
import simd

/// A region of one part of an assembly, read in the assembly's frame.
public struct CADPartRegion: Equatable, Sendable {
    public var part: String
    public var region: CADRegion

    public init(part: String, region: CADRegion) {
        self.part = part
        self.region = region
    }
}

/// A load on one part of an assembly; its region and direction are in the assembly's frame.
public struct CADPartLoad: Equatable, Sendable {
    public var part: String
    public var load: CADLoad

    public init(part: String, load: CADLoad) {
        self.part = part
        self.load = load
    }
}

/// The parts of an assembly held and pushed as one, each of its own material, bonded where they touch, as if glued or welded.
public struct CADAssemblyStudy: Equatable, Sendable {
    /// The material of each part, by its name.
    public var materials: [String: CADMaterial]
    public var supports: [CADPartRegion]
    public var loads: [CADPartLoad]
    /// The acceleration of gravity in the assembly's frame, m/s²; nil for none.
    public var gravity: SIMD3<Double>?
    /// The longest edge of a mesh element, millimetres; nil lets the engine choose.
    public var meshSize: Double?
    /// The screws tightened before the loads come: each a part of the assembly.
    public var screws: [CADScrew]
    /// The joints welded, judged against how the loads that are not steady come and go.
    public var welds: [CADWeld]
    public var cycle: CADCycle?
    /// Whether the force across each joint is measured: welds need it, and so does wear.
    public var jointForces = false

    public init(
        materials: [String: CADMaterial], supports: [CADPartRegion], loads: [CADPartLoad], gravity: SIMD3<Double>? = nil, meshSize: Double? = nil,
        screws: [CADScrew] = [], welds: [CADWeld] = [], cycle: CADCycle? = nil
    ) {
        self.materials = materials
        self.supports = supports
        self.loads = loads
        self.gravity = gravity
        self.meshSize = meshSize
        self.screws = screws
        self.welds = welds
        self.cycle = cycle
    }

    /// What is wrong with the study of the parts named `parts` before a solver sees it; nil when it can be tried.
    public func problem(parts: [String]) -> String? {
        let named = parts.joined(separator: ", ")
        for part in parts where materials[part] == nil { return "part \(part) has no material" }
        for part in parts {
            if let problem = materials[part]?.problem() { return "\(part): \(problem)" }
        }
        if supports.isEmpty { return "a study needs at least one support: a face of a part that holds it still" }
        if loads.isEmpty && gravity == nil && screws.isEmpty {
            return "a study needs at least one load: a force or a pressure on a face of a part, gravity, or a screw tightened"
        }
        for (index, screw) in screws.enumerated() {
            if !parts.contains(screw.part) { return "screw \(index + 1): \(screw.part) is no part of the assembly; the parts are \(named)" }
            if let problem = screw.problem() { return "screw \(index + 1): \(problem)" }
        }
        if !welds.isEmpty {
            guard let cycle else { return "welded joints need a cycle: how the loads come and go" }
            if let problem = cycle.problem() { return "cycle: \(problem)" }
            if !loads.contains(where: { !$0.load.steady }) { return "a weld wears by the loads that come and go: every load is steady" }
        }
        for (index, weld) in welds.enumerated() {
            guard weld.between.count == 2, weld.between[0] != weld.between[1], weld.between.allSatisfy(parts.contains) else {
                return "weld \(index + 1): between must name two parts of the assembly; the parts are \(named)"
            }
            for part in weld.between where !["steel", "stainless steel"].contains(materials[part]?.name ?? "") {
                return "weld \(index + 1): \(part) is of \(materials[part]?.name ?? "no material"); EN 1993-1-9 judges welds in steel, and aluminium's EN 1999-1-3 is not in yet"
            }
            if !(weld.category > 0 && weld.shearCategory > 0) { return "weld \(index + 1): its categories must be above 0" }
        }
        for (index, support) in supports.enumerated() {
            if !parts.contains(support.part) { return "support \(index + 1): \(support.part) is no part of the assembly; the parts are \(named)" }
            if let problem = support.region.problem() { return "support \(index + 1): \(problem)" }
        }
        for (index, load) in loads.enumerated() {
            if !parts.contains(load.part) { return "load \(index + 1): \(load.part) is no part of the assembly; the parts are \(named)" }
            if let problem = load.load.problem() { return "load \(index + 1): \(problem)" }
        }
        if let gravity, let problem = CADStudy.problem(ofGravity: gravity) { return problem }
        if let meshSize, !(meshSize > 0 && meshSize.isFinite) { return "mesh size must be a positive length in mm" }
        return nil
    }
}

/// What a study of an assembly found, in the assembly's frame: the stress in each part and how far the assembly moves.
public struct CADAssemblyStress: Equatable, Sendable {
    public struct Part: Equatable, Sendable {
        public var name: String
        /// The largest von Mises stress in the part, Pa, and where, metres; and the largest two element sizes from every support and
        /// joint, where the stress depends on how they are idealized.
        public var maxVonMises: Double
        public var vonMisesAt: SIMD3<Double>
        public var maxVonMisesAway: Double
        public var vonMisesAwayAt: SIMD3<Double>
        /// The part's yield strength over those two.
        public var safetyFactor: Double
        public var safetyFactorAway: Double
        /// Kilograms.
        public var mass: Double
    }

    /// A face where two parts are bonded, read from the stress across it: whether a real joint, not bonded, would open there or
    /// slide.
    public struct Joint: Equatable, Sendable {
        /// The names of the two parts.
        public var between: [String]
        /// Square metres.
        public var area: Double
        /// The share of the face, by its nodes, that the parts pull apart: a joint that is not bonded opens there.
        public var openingShare: Double
        /// The largest pull across the face, Pa, and where, metres.
        public var maxTension: Double
        public var tensionAt: SIMD3<Double>
        /// The friction the joint needs not to slide as a whole: the shear on the face over the pressure on it. Nil when nothing
        /// presses it.
        public var frictionNeeded: Double?
        /// With screws, the above is at their largest preload; these at their least, less settling, and the force pressing the face
        /// shut at both, N.
        public var openingShareLow: Double?
        public var frictionNeededLow: Double?
        public var clampLow: Double?
        public var clampHigh: Double?
        /// N across the face along its normal (a pull above 0) and in it, under the loads without the screws' preload, or only under
        /// those that come and go when a weld is judged and some stay; measured when the study asks for joint forces.
        public var normalForce: Double?
        public var shearForce: Double?
    }

    /// A welded joint by EN 1993-1-9: the nominal ranges across it and the cycles they take, nil where they wear nothing.
    public struct Weld: Equatable, Sendable {
        public var between: [String]
        public var category: Double
        public var shearCategory: Double
        /// Pa: (1 − R) times the force across the face over its area.
        public var range: Double
        public var shearRange: Double
        public var life: Double?
        public var shearLife: Double?
        /// Both at once, by Miner.
        public var combinedLife: Double?
    }

    /// A screw tightened: the joint's resilience it measured, what settling took, its preload and the force in it with the loads on.
    public struct Screw: Equatable, Sendable {
        public var name: String
        /// m/N: how far the screw and what it clamps give for each newton between them.
        public var resilience: Double
        /// N.
        public var settlingLoss: Double
        public var preloadLow: Double
        public var preloadHigh: Double
        /// N the loads add to the screw, measured across its shank.
        public var loadForce: Double
        public var forceLow: Double
        public var forceHigh: Double
        /// N the screw may be tightened to, its thread twisting it (VDI 2230), and its largest preload over that.
        public var assemblyLimit: Double
        /// R_p0.2 A_s over the largest force in it with the loads on.
        public var serviceSafety: Double
    }

    public var parts: [Part]
    /// How far the most moved node goes, metres; where it stood and which way it went.
    public var maxDisplacement: Double
    public var displacementAt: SIMD3<Double>
    public var displacement: SIMD3<Double>
    /// The faces where two parts touch and were bonded.
    public var joints: [Joint]
    public var screws: [Screw]
    public var welds: [Weld]
    public var nodes: Int
    public var elements: Int
    /// The element size the mesh was made with, millimetres.
    public var meshSize: Double
    public var seconds: Double
}

import Foundation
import simd

/// One part left to vibrate: held where its supports say, or nowhere.
public struct CADModeStudy: Equatable, Sendable {
    /// The most modes a study looks for.
    public static let mostModes = 30

    public var material: CADMaterial
    /// Regions that hold the part still. With none the part is free; modes below 0.1 Hz, the part moving as a whole, are not looked for.
    public var supports: [CADRegion]
    /// How many modes of the part bending, twisting or stretching to find, lowest first.
    public var count: Int
    /// The longest edge of a mesh element, millimetres; nil lets the engine choose.
    public var meshSize: Double?

    public init(material: CADMaterial, supports: [CADRegion] = [], count: Int = 6, meshSize: Double? = nil) {
        self.material = material
        self.supports = supports
        self.count = count
        self.meshSize = meshSize
    }

    /// What is wrong with the study before a solver sees it; nil when it can be tried.
    public func problem() -> String? {
        if let problem = material.problem() { return problem }
        for (index, support) in supports.enumerated() {
            if let problem = support.problem() { return "support \(index + 1): \(problem)" }
        }
        if !(1...Self.mostModes).contains(count) { return "count must be 1 to \(Self.mostModes) modes" }
        if let meshSize, !(meshSize > 0 && meshSize.isFinite) { return "mesh size must be a positive length in mm" }
        return nil
    }
}

/// How a part vibrates: its natural frequencies, lowest first, and how it moves in each.
public struct CADModes: Equatable, Sendable {
    public struct Mode: Equatable, Sendable {
        public var hertz: Double
        /// Where the part moves most in the mode, metres, and which way, a unit vector. How far it moves means nothing: a mode
        /// is a shape, its size is set by what shakes the part.
        public var movesMostAt: SIMD3<Double>
        public var direction: SIMD3<Double>
    }

    /// The modes of the part bending, twisting or stretching, lowest first.
    public var modes: [Mode]
    /// Kilograms of the whole part.
    public var mass: Double
    public var nodes: Int
    public var elements: Int
    /// The element size the mesh was made with, millimetres.
    public var meshSize: Double
    public var seconds: Double
}

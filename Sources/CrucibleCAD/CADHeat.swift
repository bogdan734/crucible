import Foundation
import simd

/// A face kept at a temperature, kelvin: one in a bath, against a hot plate, or cooled hard.
public struct CADHeldTemperature: Codable, Equatable, Sendable {
    public var region: CADRegion
    public var kelvin: Double

    public init(region: CADRegion, kelvin: Double) {
        self.region = region
        self.kelvin = kelvin
    }
}

/// Heat let in through a face, watts spread evenly over it: from a heater, a hot neighbour, sunlight. Negative takes heat out.
public struct CADHeatInflow: Codable, Equatable, Sendable {
    public var region: CADRegion
    public var watts: Double

    public init(region: CADRegion, watts: Double) {
        self.region = region
        self.watts = watts
    }
}

/// Air or a liquid that carries heat away from faces: the film coefficient, W/(m2 K), and the temperature far from the face, kelvin.
/// Without a region it covers every face nothing else holds, lets heat in or cools.
public struct CADConvection: Codable, Equatable, Sendable {
    public var region: CADRegion?
    public var coefficient: Double
    public var ambient: Double

    public init(region: CADRegion? = nil, coefficient: Double, ambient: Double) {
        self.region = region
        self.coefficient = coefficient
        self.ambient = ambient
    }
}

/// One part heated and cooled until its temperature settles, and, when it is held somewhere, the stress of the growth it is not let make.
public struct CADHeatStudy: Equatable, Sendable {
    /// 0 °C in kelvin.
    public static let zeroCelsius = 273.15

    public var material: CADMaterial
    public var held: [CADHeldTemperature]
    public var inflows: [CADHeatInflow]
    public var convection: [CADConvection]
    /// Watts made evenly inside the part (losses of a motor, a coil, a chip); nil for none.
    public var power: Double?
    /// Regions that hold the part still. With none the temperature is all the study says.
    public var supports: [CADRegion]
    /// The acceleration of gravity in the part's own frame, m/s², for the weight of a part that is held; nil for none.
    public var gravity: SIMD3<Double>?
    /// The temperature at which the part is free of stress, kelvin: the one it was made or put together at.
    public var reference: Double
    /// Points in the part's frame, metres, whose temperature (and stress, when the part is held) the answer gives.
    public var probes: [SIMD3<Double>]
    /// The longest edge of a mesh element, millimetres; nil lets the engine choose.
    public var meshSize: Double?

    public init(
        material: CADMaterial, held: [CADHeldTemperature] = [], inflows: [CADHeatInflow] = [], convection: [CADConvection] = [], power: Double? = nil,
        supports: [CADRegion] = [], gravity: SIMD3<Double>? = nil, reference: Double = 293.15, probes: [SIMD3<Double>] = [], meshSize: Double? = nil
    ) {
        self.material = material
        self.held = held
        self.inflows = inflows
        self.convection = convection
        self.power = power
        self.supports = supports
        self.gravity = gravity
        self.reference = reference
        self.probes = probes
        self.meshSize = meshSize
    }

    /// What is wrong with the study before a solver sees it; nil when it can be tried. Heat that cannot leave the part (only let in, or
    /// made inside) has no steady temperature, so a face held at a temperature or cooled by air is needed.
    public func problem() -> String? {
        if let problem = material.problem() { return problem }
        guard let conductivity = material.conductivity, conductivity > 0, conductivity.isFinite else {
            return "material \(material.name) needs its thermal conductivity, W/(m K), to be heated"
        }
        if !supports.isEmpty, !(material.expansion.map { $0 > 0 && $0.isFinite } ?? false) {
            return "material \(material.name) needs its thermal expansion, 1/K, for the stress of a part that is held"
        }
        if held.isEmpty && convection.isEmpty {
            return "the heat has no way out: hold a face at a temperature or put air round the part, or the part would heat for ever"
        }
        for (index, given) in held.enumerated() {
            if let problem = given.region.problem() { return "held temperature \(index + 1): \(problem)" }
            if !(given.kelvin > 0 && given.kelvin.isFinite) { return "held temperature \(index + 1) must be above absolute zero" }
        }
        for (index, given) in inflows.enumerated() {
            if let problem = given.region.problem() { return "inflow \(index + 1): \(problem)" }
            if !given.watts.isFinite || given.watts == 0 { return "inflow \(index + 1) must be a number of watts other than 0" }
        }
        for (index, given) in convection.enumerated() {
            if let problem = given.region?.problem() { return "air \(index + 1): \(problem)" }
            if !(given.coefficient > 0 && given.coefficient.isFinite) { return "air \(index + 1) needs a film coefficient above 0 W/(m2 K)" }
            if !(given.ambient > 0 && given.ambient.isFinite) { return "air \(index + 1) must be above absolute zero" }
        }
        if let power, !(power > 0 && power.isFinite) { return "the power made inside must be a number of watts above 0" }
        for (index, support) in supports.enumerated() {
            if let problem = support.problem() { return "support \(index + 1): \(problem)" }
        }
        if let gravity {
            if supports.isEmpty { return "gravity is felt only where the part is held: give supports with it" }
            if let problem = CADStudy.problem(ofGravity: gravity) { return problem }
        }
        if !(reference > 0 && reference.isFinite) { return "the reference temperature must be above absolute zero" }
        if probes.contains(where: { !($0.x.isFinite && $0.y.isFinite && $0.z.isFinite) }) { return "a probe must be a point [x, y, z] of finite numbers" }
        if let meshSize, !(meshSize > 0 && meshSize.isFinite) { return "mesh size must be a positive length in mm" }
        return nil
    }
}

/// Where the temperature of a part settles, in the part's own frame.
public struct CADHeat: Equatable, Sendable {
    /// What the node of the mesh nearest to a probe says: where it is, metres (within half an element of the probe), its temperature,
    /// kelvin, and its von Mises stress, Pa, when the part is held.
    public struct Probe: Equatable, Sendable {
        public var at: SIMD3<Double>
        public var kelvin: Double
        public var vonMises: Double?
    }

    public var hottest: Double
    public var hottestAt: SIMD3<Double>
    public var coldest: Double
    public var coldestAt: SIMD3<Double>
    /// The least margin of a held part judged at each point by the yield its material keeps at that point's temperature, among the
    /// points two element sizes from every support: the margin, where (metres), the temperature there (kelvin), the share of the
    /// yield kept there and the von Mises stress there (Pa).
    public struct HotSafety: Equatable, Sendable {
        public var factor: Double
        public var at: SIMD3<Double>
        public var kelvin: Double
        public var share: Double
        public var vonMises: Double
    }

    public var probes: [Probe]
    /// The stress of a held part that its growth makes and how far it moves, as a strength study tells them; the safety factors are
    /// of the yield strength at room temperature. Nil when nothing holds the part.
    public var stress: CADStress?
    /// Nil when nothing holds the part, when its material has no table of hot strength, or when every stressed point is past it.
    public var hotSafety: HotSafety? = nil
    /// Some stressed point is hotter than the material's table reaches: no margin can be given there.
    public var beyondHotTable = false
    public var nodes: Int
    public var elements: Int
    public var meshSize: Double
    public var seconds: Double
}

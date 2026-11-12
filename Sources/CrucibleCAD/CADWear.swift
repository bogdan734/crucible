import Foundation

/// A joint of an assembly whose parts slide on each other under the force pressing it shut: how far each cycle, how many cycles, how
/// it is oiled, how the two metals pair when the table does not know, and the depth that may be worn.
public struct CADWear: Equatable, Sendable {
    /// The names of the two parts.
    public var between: [String]
    /// Metres slid each cycle: a stroke, or an angle times a radius.
    public var slide: Double
    public var cycles: Double
    public var lubrication: CADWearRules.Lubrication
    public var pairing: CADWearRules.Pairing?
    /// Metres; nil when none is asked.
    public var allowable: Double?

    public init(
        between: [String], slide: Double, cycles: Double, lubrication: CADWearRules.Lubrication, pairing: CADWearRules.Pairing? = nil,
        allowable: Double? = nil
    ) {
        self.between = between
        self.slide = slide
        self.cycles = cycles
        self.lubrication = lubrication
        self.pairing = pairing
        self.allowable = allowable
    }

    /// What the rules cannot count for the parts named `parts`, of `materials`, before any solve; nil when they can.
    public func problem(materials: [String: CADMaterial], parts: [String]) -> String? {
        guard between.count == 2, between[0] != between[1], between.allSatisfy(parts.contains) else {
            return "between must name two parts of the assembly; the parts are \(parts.joined(separator: ", "))"
        }
        if !(slide > 0 && slide.isFinite) { return "slidePerCycleMm must be more than 0: how far the faces slide each cycle" }
        if !(cycles > 0 && cycles.isFinite) { return "cycles must be more than 0" }
        if let allowable, !(allowable > 0 && allowable.isFinite) { return "allowableMm must be more than 0: the depth that may be worn" }
        var families: [CADFamily] = []
        for part in between {
            guard let material = materials[part] else { return "part \(part) has no material" }
            if material.family == .abs {
                return "\(part) is of ABS: a plastic bearing needs its grade's PV limit and specific wear rate, which are not here"
            }
            guard let family = material.family else { return "\(material.name) has no hardness here: wear needs the Brinell hardness of both parts" }
            families.append(family)
        }
        if pairing == nil && CADWearRules.pairing(families[0], families[1]) == nil {
            let names = between.compactMap { materials[$0]?.name }
            return "how \(names[0]) and \(names[1]) pair is not in the table: give pairing, identical, compatible, partly or incompatible"
        }
        return nil
    }

    /// How far the joint wears when `force` N, its least and its most, presses its `area` m² shut, the parts being of `materials`; nil
    /// when nothing presses it. Call it only when `problem` finds nothing.
    public func worn(force: ClosedRange<Double>, area: Double, materials: [String: CADMaterial]) -> CADWorn? {
        guard force.upperBound > 0, let first = materials[between[0]], let second = materials[between[1]], let a = first.family, let b = second.family,
            let hardA = CADWearRules.brinell(a), let hardB = CADWearRules.brinell(b), let paired = pairing ?? CADWearRules.pairing(a, b)
        else { return nil }
        let (softer, brinell) = hardA <= hardB ? (between[0], hardA) : (between[1], hardB)
        let hardness = CADWearRules.hardness(brinell: brinell), k = CADWearRules.coefficient(lubrication, paired)
        let distance = slide * cycles, scatter = CADWearRules.scatter
        let least = CADWearRules.volume(coefficient: k / scatter, force: max(0, force.lowerBound), distance: distance, hardness: hardness)
        let most = CADWearRules.volume(coefficient: k * scatter, force: force.upperBound, distance: distance, hardness: hardness)
        var worn = CADWorn(
            softer: softer, brinell: brinell, hardness: hardness, pairing: paired, coefficient: k, force: force, area: area, volume: least...most,
            depth: least / area...most / area)
        if let allowable {
            // The cycles that wear `allowable` deep at the most rate, and at the least; for ever when nothing presses at the least.
            let perCycle = (least / area / cycles)...(most / area / cycles)
            worn.cyclesToAllowable = allowable / perCycle.upperBound...(perCycle.lowerBound > 0 ? allowable / perCycle.lowerBound : .infinity)
        }
        return worn
    }
}

/// What sliding wears off a joint, spread evenly over its face: the softer part, its hardness, the coefficient used, the force and the
/// face, and the volume and depth from a third of the coefficient at the least force to three times it at the most.
public struct CADWorn: Equatable, Sendable {
    public var softer: String
    /// kgf/mm², and in pascals.
    public var brinell: Double
    public var hardness: Double
    public var pairing: CADWearRules.Pairing
    public var coefficient: Double
    /// N pressing the joint shut, the least and the most; m².
    public var force: ClosedRange<Double>
    public var area: Double
    /// m³ and m.
    public var volume: ClosedRange<Double>
    public var depth: ClosedRange<Double>
    /// The cycles in which the allowable depth is worn, the fewest and the most; nil when none was asked.
    public var cyclesToAllowable: ClosedRange<Double>?
}

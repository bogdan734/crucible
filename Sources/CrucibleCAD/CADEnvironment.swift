import Foundation

/// Where a part lives and for how long: ISO 9223's class of the atmosphere round it, the years it must last, whether it stands outdoors,
/// the temperature it works at, and the zinc on its steel.
public struct CADEnvironment: Equatable, Sendable {
    public var corrosivity: CADEnvironmentRules.Corrosivity
    public var years: Double
    public var outdoors: Bool
    /// °C the part works at; nil for room temperature. A heat study takes the temperatures it finds instead.
    public var celsius: Double?
    /// The zinc coat on carbon steel, metres; 0 for bare.
    public var zinc: Double

    public init(corrosivity: CADEnvironmentRules.Corrosivity, years: Double, outdoors: Bool = false, celsius: Double? = nil, zinc: Double = 0) {
        self.corrosivity = corrosivity
        self.years = years
        self.outdoors = outdoors
        self.celsius = celsius
        self.zinc = zinc
    }

    /// What is wrong with it before it is used; nil when it can be.
    func problem() -> String? {
        if !(years > 0 && years.isFinite) { return "years must be more than 0: how long the part must last" }
        if !(zinc >= 0 && zinc.isFinite) { return "zincUm must be 0 or more: the thickness of the zinc on the steel in µm" }
        if let celsius, !(celsius > -273.15 && celsius.isFinite) { return "celsius must be above absolute zero, -273.15" }
        return nil
    }
}

/// What the air and the years do to one part: how much its steel loses and what that leaves of its wall and its margin, how long a
/// plastic takes to lose half its strength by heat, and what is flagged without a number.
public struct CADLife: Equatable, Sendable {
    public enum Flag: Equatable, Sendable {
        /// Aluminium, stainless steel and titanium do not thin evenly: they stay passive or pit, and no depth is counted.
        case pits
        /// Stainless steel in C4 or worse pits and corrodes in crevices, and warm and under tension it can crack.
        case salt
        /// A metal at or above the temperature, °C, from which it creeps under a load that stays.
        case creep(from: Double)
        /// ABS creeps at room temperature; `overLimit` when the stress is above a third of its yield, where a load that stays is
        /// not judged by yield.
        case plasticCreep(overLimit: Bool)
        /// ABS outdoors yellows and turns brittle at the surface within months, bare.
        case sunlight
        /// A plastic that loses half of its strength by heat within the years asked.
        case heatAgeing
        /// Loads that come and go in C3 or worse: corrosion takes the endurance limit away.
        case corrosionFatigue
        /// A material of one's own: nothing is known of what the air and the years do to it.
        case unknown
    }

    /// The temperature it was judged at, °C.
    public var celsius: Double
    /// Metres of carbon steel lost from each face, the least and the most; nil for a material that does not thin evenly.
    public var loss: ClosedRange<Double>?
    /// The years its zinc coat lasts, the shortest and the longest (infinite for ever); nil without one.
    public var zincYears: ClosedRange<Double>?
    /// The thinnest wall, metres, and what the loss leaves of it.
    public var wall: Double?
    public var wallLeft: ClosedRange<Double>?
    /// The safety factor once the wall has thinned, the least and the most: the factor given times the square of the share left.
    public var safetyFactor: ClosedRange<Double>?
    /// The hours a plastic takes at `celsius` to lose half of its strength by heat.
    public var halfLifeHours: Double?
    public var flags: [Flag]

    /// The life of a part of `material` in `environment` at `celsius`, its thinnest wall `wall` metres, its safety factor and the largest
    /// stress away from its supports, Pa, as a study found them, and whether its loads come and go.
    public static func of(
        _ material: CADMaterial, in environment: CADEnvironment, celsius: Double, wall: Double?, safetyFactor: Double?, stress: Double?, cycled: Bool
    ) -> CADLife {
        var life = CADLife(celsius: celsius, flags: [])
        guard let family = material.family else {
            life.flags = [.unknown]
            return life
        }
        let air = environment.corrosivity
        switch family {
        case .carbonSteel:
            let loss = CADEnvironmentRules.steelLoss(in: air, years: environment.years, zinc: environment.zinc)
            life.loss = loss
            if environment.zinc > 0 { life.zincYears = CADEnvironmentRules.zincYears(environment.zinc, in: air) }
            if let wall, wall.isFinite {
                life.wall = wall
                life.wallLeft = max(0, wall - 2 * loss.upperBound)...max(0, wall - 2 * loss.lowerBound)
                if let safetyFactor {
                    life.safetyFactor =
                        safetyFactor * CADEnvironmentRules.keptSafety(wall: wall, loss: loss.upperBound)...safetyFactor
                        * CADEnvironmentRules.keptSafety(wall: wall, loss: loss.lowerBound)
                }
            }
        case .stainlessSteel, .aluminium, .titanium:
            life.flags.append(.pits)
            if family == .stainlessSteel && air >= .c4 { life.flags.append(.salt) }
        case .abs:
            let hours = CADEnvironmentRules.halfLifeHours(celsius: celsius, index: CADEnvironmentRules.absThermalIndex)
            life.halfLifeHours = hours
            if hours < environment.years * CADEnvironmentRules.hoursPerYear { life.flags.append(.heatAgeing) }
            life.flags.append(.plasticCreep(overLimit: (stress ?? 0) > material.yieldStrength / 3))
            if environment.outdoors { life.flags.append(.sunlight) }
        }
        if let from = CADEnvironmentRules.creepFrom(family), celsius >= from { life.flags.append(.creep(from: from)) }
        if cycled && family != .abs && air >= .c3 { life.flags.append(.corrosionFatigue) }
        return life
    }
}

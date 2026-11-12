import Foundation

/// What the air and the years do to a material, by `docs/research/2026-11-12-s10-life-note.md` §5 and §6: the uniform atmospheric loss
/// of carbon steel and zinc by ISO 9223 and ISO 9224, the heat ageing of a plastic by the 10 K rule from its relative thermal index
/// (UL 746B), and the temperatures from which metals creep. The rates of C1 for steel and of C1 to C3 for zinc were read from the
/// standard's tables as quoted by the Hot Dip Galvanizers Association of Southern Africa (info sheet 8); the others, the exponents, the
/// index of ABS and the creep temperatures are written from memory and not checked against their texts (не проверено).
public enum CADEnvironmentRules {
    /// ISO 9223's classes of atmospheric corrosivity, named by what carbon steel and zinc lose in the first year.
    public enum Corrosivity: String, CaseIterable, Comparable, Sendable {
        case c1 = "C1", c2 = "C2", c3 = "C3", c4 = "C4", c5 = "C5", cx = "CX"

        /// The upper ends of the classes, µm a year: carbon steel, zinc.
        private static let tops: [(steel: Double, zinc: Double)] = [(1.3, 0.1), (25, 0.7), (50, 2.1), (80, 4.2), (200, 8.4), (700, 25)]

        private var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }

        /// What carbon steel loses in the first year, m/a: a class reaches from the top of the one below to its own.
        public var steelRate: ClosedRange<Double> { (index == 0 ? 0 : Self.tops[index - 1].steel) * 1e-6...Self.tops[index].steel * 1e-6 }
        /// What zinc loses in the first year, m/a.
        public var zincRate: ClosedRange<Double> { (index == 0 ? 0 : Self.tops[index - 1].zinc) * 1e-6...Self.tops[index].zinc * 1e-6 }

        /// An atmosphere of the class, in words.
        public var words: String {
            ["heated indoors", "unheated or rural", "urban or a mild coast", "industrial or coastal", "a salt coast or harsh industry",
             "offshore or tropical"][index]
        }

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.index < rhs.index }
    }

    /// ISO 9224's time exponent of carbon steel, and its upper bound.
    public static let steelExponent = 0.523
    public static let steelExponentUpper = 0.575

    /// What a face loses in `years` at the first-year `rate`, in the rate's length: `r t^b` for 20 years, then on along its slope at 20.
    public static func loss(rate: Double, years: Double, exponent: Double) -> Double {
        let knee = 20.0
        guard years > knee else { return rate * pow(years, exponent) }
        return rate * (pow(knee, exponent) + exponent * pow(knee, exponent - 1) * (years - knee))
    }

    /// The years a zinc coat `thickness` metres thick lasts in `corrosivity`, at its highest rate and at its lowest: thickness over rate,
    /// for ever where the class's lowest is nothing.
    public static func zincYears(_ thickness: Double, in corrosivity: Corrosivity) -> ClosedRange<Double> {
        let rate = corrosivity.zincRate
        return thickness / rate.upperBound...(rate.lowerBound > 0 ? thickness / rate.lowerBound : .infinity)
    }

    /// What carbon steel loses from each face over `years` in `corrosivity` once a zinc coat `zinc` metres thick is gone (0 for bare): the
    /// least at the class's lowest rate and the mean exponent after the coat's longest life, the most at its highest rate and the upper
    /// exponent after its shortest.
    public static func steelLoss(in corrosivity: Corrosivity, years: Double, zinc: Double) -> ClosedRange<Double> {
        let coat = zinc > 0 ? zincYears(zinc, in: corrosivity) : 0...0
        let least = loss(rate: corrosivity.steelRate.lowerBound, years: max(0, years - coat.upperBound), exponent: steelExponent)
        let most = loss(rate: corrosivity.steelRate.upperBound, years: max(0, years - coat.lowerBound), exponent: steelExponentUpper)
        return least...most
    }

    /// The share of its safety factor a wall `wall` thick keeps once each of its faces has lost `loss`: the square of the share of
    /// the wall left, as in bending, the safe side; none once it is gone.
    public static func keptSafety(wall: Double, loss: Double) -> Double {
        let left = max(0, wall - 2 * loss) / wall
        return left * left
    }

    /// The hours a plastic takes to lose half of a property at `celsius`, its relative thermal index `index` °C being where that takes
    /// 100 000 h: half as long for each 10 K hotter.
    public static func halfLifeHours(celsius: Double, index: Double) -> Double { 100_000 * pow(2, (index - celsius) / 10) }

    /// Hours in a year of 365.25 days.
    public static let hoursPerYear = 8766.0

    /// The relative thermal index of generic ABS, °C.
    public static let absThermalIndex = 60.0

    /// The temperature, °C, from which a metal under a load that stays creeps: about 0.3 to 0.4 of its melting point in kelvin, the
    /// lower end of each range; nil for ABS, which creeps at room temperature.
    public static func creepFrom(_ family: CADFamily) -> Double? {
        switch family {
        case .carbonSteel: 370
        case .stainlessSteel: 425
        case .aluminium: 100
        case .titanium: 300
        case .abs: nil
        }
    }

    /// Of two metals that touch in `corrosivity`, the one that corrodes faster where the joint is wet: aluminium before steel, stainless
    /// steel and titanium; carbon steel before stainless steel and titanium. Nil when they are alike, when either is no metal, and in
    /// air drier than C3.
    public static func lessNoble(_ a: CADFamily, _ b: CADFamily, in corrosivity: Corrosivity) -> CADFamily? {
        func rank(_ family: CADFamily) -> Int? {
            switch family {
            case .aluminium: 0
            case .carbonSteel: 1
            case .stainlessSteel, .titanium: 2
            case .abs: nil
            }
        }
        guard corrosivity >= .c3, let first = rank(a), let second = rank(b), first != second else { return nil }
        return first < second ? a : b
    }
}

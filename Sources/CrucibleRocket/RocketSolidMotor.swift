import Foundation

/// A solid propellant: its density, kg/m³, its burn rate by Saint-Robert's law r = a pⁿ over ranges of pressure, and its gas as the
/// ideal rocket sees it: the chamber temperature, K, the molar mass, kg/mol, and γ.
public struct RocketSolidPropellant: Equatable, Sendable {
    /// From `from` Pa up to the next range: `coefficient`, m/s per Paⁿ, and `exponent`.
    public struct BurnRate: Equatable, Sendable {
        public var from: Double
        public var coefficient: Double
        public var exponent: Double

        public init(from: Double, coefficient: Double, exponent: Double) {
            self.from = from
            self.coefficient = coefficient
            self.exponent = exponent
        }
    }

    public var name: String
    public var density: Double
    /// Rising by `from`.
    public var burnRate: [BurnRate]
    public var temperature: Double
    public var molarMass: Double
    public var gamma: Double
    public var source: String

    public init(name: String, density: Double, burnRate: [BurnRate], temperature: Double, molarMass: Double, gamma: Double, source: String) {
        self.name = name
        self.density = density
        self.burnRate = burnRate.sorted { $0.from < $1.from }
        self.temperature = temperature
        self.molarMass = molarMass
        self.gamma = gamma
        self.source = source
    }

    /// m/s the surface burns back at `pressure` Pa, by the range the pressure is in.
    public func burnRate(at pressure: Double) -> Double {
        let range = burnRate.last { $0.from <= pressure } ?? burnRate[0]
        return range.coefficient * pow(pressure, range.exponent)
    }

    /// m/s: the ideal c* of its gas.
    public var characteristicVelocity: Double {
        RocketIdeal.characteristicVelocity(temperature: temperature, molarMass: molarMass, gamma: gamma)
    }
}

/// A solid motor: grains burning together in one chamber, a nozzle of a throat diameter, m, and an area ratio, and the share of the ideal
/// thrust it delivers. The chamber is quasi-steady: at each web the pressure is where the gas the grains make leaves through the throat,
/// ρ r(p) A_b = p A_t / c*; the gas the growing port holds is left out.
public struct RocketSolidMotor: Equatable, Sendable {
    public var grains: [RocketGrain]
    public var propellant: RocketSolidPropellant
    public var throatDiameter: Double
    public var areaRatio: Double
    public var efficiency: Double

    public init(grains: [RocketGrain], propellant: RocketSolidPropellant, throatDiameter: Double, areaRatio: Double, efficiency: Double) {
        self.grains = grains
        self.propellant = propellant
        self.throatDiameter = throatDiameter
        self.areaRatio = areaRatio
        self.efficiency = efficiency
    }

    /// One step of the burn, at its middle: s, Pa, N, kg/s and m² of burning surface.
    public struct Point: Equatable, Sendable {
        public var time: Double
        public var pressure: Double
        public var thrust: Double
        public var massFlow: Double
        public var burningArea: Double
    }

    /// The motor fired: its points, N·s, s, kg of propellant burnt, the peak pressure, Pa, the mean thrust, N, and its class by impulse.
    public struct Curve: Equatable, Sendable {
        public var points: [Point]
        public var totalImpulse: Double
        public var burnTime: Double
        public var propellantMass: Double
        public var peakPressure: Double
        public var averageThrust: Double
        public var impulseClass: String
    }

    /// The motor fired into air at `ambient` Pa, in 400 steps of web; a thrust the air would push below nought is held at nought.
    public func fire(ambient: Double) throws -> Curve {
        let regressions = Dictionary(grouping: grains) { $0 }.map { ($0.key.regression(), Double($0.value.count)) }
        let web = regressions.map(\.0.web).max() ?? 0
        let throat = Double.pi / 4 * throatDiameter * throatDiameter, speed = propellant.characteristicVelocity
        let ratio = RocketIdeal.pressureRatio(gamma: propellant.gamma, areaRatio: areaRatio)
        let steps = 400, step = web / Double(steps)
        var (points, time, impulse, mass) = ([Point](), 0.0, 0.0, 0.0)
        for index in 0..<steps {
            let burnt = (Double(index) + 0.5) * step
            let area = regressions.reduce(0.0) { $0 + $1.1 * $1.0.at(web: burnt).burningArea }
            guard area > 0 else { continue }
            let pressure = try balance(area: area, throat: throat, speed: speed)
            let rate = propellant.burnRate(at: pressure), duration = step / rate
            let coefficient = RocketIdeal.thrustCoefficient(gamma: propellant.gamma, pressureRatio: ratio, ambientRatio: ambient / pressure)
            let thrust = max(0, efficiency * coefficient * pressure * throat), flow = propellant.density * rate * area
            points.append(Point(time: time + duration / 2, pressure: pressure, thrust: thrust, massFlow: flow, burningArea: area))
            (time, impulse, mass) = (time + duration, impulse + thrust * duration, mass + flow * duration)
        }
        return Curve(
            points: points, totalImpulse: impulse, burnTime: time, propellantMass: mass, peakPressure: points.map(\.pressure).max() ?? 0,
            averageThrust: time > 0 ? impulse / time : 0, impulseClass: Self.impulseClass(impulse))
    }

    /// Pa where `area` m² of burning surface makes the gas that leaves through `throat` m² at c* `speed`: bisection on the log of the
    /// pressure between 1 kPa and 1 GPa, where the gas made less the gas let out falls through nought.
    private func balance(area: Double, throat: Double, speed: Double) throws -> Double {
        func excess(_ logPressure: Double) -> Double {
            let pressure = exp(logPressure)
            return log(propellant.density * propellant.burnRate(at: pressure) * area * speed) - log(pressure * throat)
        }
        var (low, high) = (log(1e3), log(1e9))
        guard excess(low) > 0 else { throw RocketError.noPressure }
        for _ in 0..<200 {
            let middle = (low + high) / 2
            if excess(middle) > 0 { low = middle } else { high = middle }
        }
        return exp((low + high) / 2)
    }

    /// The class of a motor of `impulse` N·s: A up to 2.5 N·s, each letter on doubling it, and below A the halves 1/2A and 1/4A.
    public static func impulseClass(_ impulse: Double) -> String {
        if impulse <= 0.625 { return "1/4A" }
        if impulse <= 1.25 { return "1/2A" }
        let index = max(0, Int(ceil(log2(impulse / 2.5))))
        return String(UnicodeScalar(UInt8(65 + index)))
    }
}

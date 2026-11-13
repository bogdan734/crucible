import Foundation

/// The air at a height: Pa, K, kg/m³, m/s and Pa·s.
public struct WorldAir: Equatable, Sendable {
    public var pressure: Double
    public var temperature: Double
    public var density: Double
    public var speedOfSound: Double
    public var viscosity: Double
}

/// The U.S. Standard Atmosphere 1976 (NOAA, NASA and USAF): the temperature linear in geopotential height layer by layer up to 84.852 km
/// (86 km geometric), the pressure from hydrostatic balance from 101 325 Pa at sea level, the density from the ideal gas with the
/// standard's molar mass and gas constant, the viscosity by Sutherland. Above its layers the air is held at their top temperature, so the
/// pressure falls by e every scale height. The standard's own small drop of the molar mass from 80 to 86 km is left out: under 0.05 % on the
/// temperature there.
public struct WorldAtmosphere: Equatable, Sendable {
    /// Where a layer starts, m of geopotential height, its temperature and pressure there, K and Pa, and its lapse, K/m.
    struct Layer: Equatable, Sendable {
        let base: Double
        let temperature: Double
        let pressure: Double
        let lapse: Double
    }

    let layers: [Layer]

    static let gravity = 9.80665
    static let molarMass = 0.0289644
    static let gasConstant = 8.31432
    /// m: the radius of the standard's Earth for geopotential height.
    static let earthRadius = 6_356_766.0

    /// The standard's layers from the bases and lapses it sets, each base pressure carried up from the one below.
    public static let standard = offset(temperature: 0, seaLevelPressure: 101_325)

    /// The standard's layers `temperature` K warmer at every height and at `seaLevelPressure` Pa at sea level, each base pressure carried
    /// up from the one below through the warmer air: the "ISA + ΔT" atmosphere of aircraft performance.
    public static func offset(temperature: Double, seaLevelPressure: Double) -> WorldAtmosphere {
        let defined: [(base: Double, lapse: Double)] = [
            (0, -0.0065), (11_000, 0), (20_000, 0.001), (32_000, 0.0028), (47_000, 0), (51_000, -0.0028), (71_000, -0.002), (84_852, 0),
        ]
        var layers = [Layer(base: 0, temperature: 288.15 + temperature, pressure: seaLevelPressure, lapse: defined[0].lapse)]
        for next in defined.dropFirst() {
            let below = layers[layers.count - 1]
            let top = below.state(at: next.base)
            layers.append(Layer(base: next.base, temperature: top.temperature, pressure: top.pressure, lapse: next.lapse))
        }
        return WorldAtmosphere(layers: layers)
    }

    /// The air at `altitude`, m above sea level.
    public func at(_ altitude: Double) -> WorldAir {
        let height = Self.earthRadius * altitude / (Self.earthRadius + altitude)
        let layer = layers.last { $0.base <= height } ?? layers[0]
        let (temperature, pressure) = layer.state(at: height)
        return WorldAir(
            pressure: pressure, temperature: temperature, density: pressure * Self.molarMass / (Self.gasConstant * temperature),
            speedOfSound: (1.4 * Self.gasConstant * temperature / Self.molarMass).squareRoot(),
            viscosity: 1.458e-6 * pow(temperature, 1.5) / (temperature + 110.4))
    }
}

extension WorldAtmosphere.Layer {
    /// K and Pa at `height`, m of geopotential height, by this layer's lapse.
    func state(at height: Double) -> (temperature: Double, pressure: Double) {
        let weight = WorldAtmosphere.gravity * WorldAtmosphere.molarMass / WorldAtmosphere.gasConstant
        guard lapse != 0 else { return (temperature, pressure * exp(-weight * (height - base) / temperature)) }
        let reached = temperature + lapse * (height - base)
        return (reached, pressure * pow(reached / temperature, -weight / lapse))
    }
}

/// The pull of a sphere of the Earth's mean radius, m/s², with no spin: what a flight round a round, still Earth feels.
/// `WorldEllipsoid` has the flattening, J2 and the spin.
public enum WorldGravity {
    /// m³/s², WGS 84.
    public static let parameter = 3.986004418e14
    /// m, the IUGG mean radius.
    public static let radius = 6_371_008.8

    public static func at(altitude: Double) -> Double {
        parameter / ((radius + altitude) * (radius + altitude))
    }
}

/// A wind that grows with height as a power of it from its speed at 10 m, blowing from an azimuth (rad clockwise from north).
public struct WorldWind: Equatable, Sendable {
    public var speed10: Double
    public var from: Double
    public var exponent: Double

    public init(speed10: Double, from: Double, exponent: Double) {
        self.speed10 = speed10
        self.from = from
        self.exponent = exponent
    }

    /// m/s east, north and up at `height` m above the ground; still on and below it.
    public func velocity(at height: Double) -> SIMD3<Double> {
        guard height > 0 else { return .zero }
        let speed = speed10 * pow(height / 10, exponent), toward = from + .pi
        return SIMD3(speed * sin(toward), speed * cos(toward), 0)
    }
}

/// Water vapour in the air: its saturation pressure over water by Magnus's formula as Alduchov and Eskridge fitted it (J. Appl.
/// Meteorology 35, 1996), e_s = 610.94 exp(17.625 t/(t + 243.04)) Pa with t in °C, within 0.4 % from −40 to 50 °C; the moist air
/// a mixture of the dry air's and the vapour's ideal gases, R 287.05 and 461.5 J/(kg·K).
public enum WorldHumidity {
    /// Pa of vapour that saturates air at `temperature` K.
    public static func saturation(temperature: Double) -> Double {
        let celsius = temperature - 273.15
        return 610.94 * exp(17.625 * celsius / (celsius + 243.04))
    }

    /// The share of the molecules that are water at `pressure` Pa, `temperature` K and `relativeHumidity` (0 to 1).
    public static func vapourFraction(pressure: Double, temperature: Double, relativeHumidity: Double) -> Double {
        relativeHumidity * saturation(temperature: temperature) / pressure
    }

    /// kg/m³ of moist air: the dry part's density at its partial pressure plus the vapour's.
    public static func density(pressure: Double, temperature: Double, relativeHumidity: Double) -> Double {
        let vapour = relativeHumidity * saturation(temperature: temperature)
        return (pressure - vapour) / (287.05 * temperature) + vapour / (461.5 * temperature)
    }
}

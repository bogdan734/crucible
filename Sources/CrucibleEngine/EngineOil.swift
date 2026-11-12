import Foundation

/// An engine oil by its SAE J300 grade: the kinematic viscosity at 40 °C and 100 °C, and between and beyond them by Walther's
/// equation (ASTM D341), lg lg(ν + 0.7) = A − B lg T, ν in mm²/s, T in K. The 100 °C classes are J300's; the values at 40 °C of 0W-20,
/// 5W-30 and 5W-40 are Royal Purple's typical properties (product data sheet, 2019); the rest are typical as remembered, не проверено.
/// A grade pins a range, not a number: a given oil's own sheet replaces these.
public struct EngineOil: Equatable, Sendable {
    public var grade: String
    /// m²/s.
    public var kinematic40: Double
    public var kinematic100: Double
    /// kg/m³ at 15 °C.
    public var density: Double
    /// J/(kg·K), near 100 °C: mineral and synthetic engine oils run 2000 to 2200, as remembered: не проверено.
    public var heatCapacity: Double

    public init(grade: String, kinematic40: Double, kinematic100: Double, density: Double = 860, heatCapacity: Double = 2100) {
        self.grade = grade
        self.kinematic40 = kinematic40
        self.kinematic100 = kinematic100
        self.density = density
        self.heatCapacity = heatCapacity
    }

    public static let grades = [
        EngineOil(grade: "0W-20", kinematic40: 45.75e-6, kinematic100: 8.6e-6),
        EngineOil(grade: "5W-30", kinematic40: 62.4e-6, kinematic100: 10.9e-6),
        EngineOil(grade: "5W-40", kinematic40: 93.7e-6, kinematic100: 14.8e-6),
        EngineOil(grade: "10W-40", kinematic40: 98e-6, kinematic100: 14.5e-6),
        EngineOil(grade: "15W-40", kinematic40: 110e-6, kinematic100: 14.8e-6),
        EngineOil(grade: "20W-50", kinematic40: 160e-6, kinematic100: 18.5e-6),
    ]

    /// The grade called `name`, whatever its case.
    public static func named(_ name: String) -> EngineOil? { grades.first { $0.grade.lowercased() == name.lowercased() } }

    /// The oil the presets' friction was fitted with, and its temperature, K.
    public static let reference = (oil: grades[1], temperature: 363.15)

    /// m²/s at `kelvin`, by Walther's equation through the two given points.
    public func kinematic(at kelvin: Double) -> Double {
        func doubleLog(_ nu: Double) -> Double { log10(log10(nu * 1e6 + 0.7)) }
        let (cool, hot) = (log10(313.15), log10(373.15))
        let slope = (doubleLog(kinematic40) - doubleLog(kinematic100)) / (hot - cool)
        let level = doubleLog(kinematic40) + slope * cool
        return (pow(10, pow(10, level - slope * log10(kelvin))) - 0.7) * 1e-6
    }

    /// Pa·s at `kelvin`: the kinematic viscosity times the density, which falls about 0.065 % a kelvin (as remembered, не проверено).
    public func viscosity(at kelvin: Double) -> Double { kinematic(at: kelvin) * density * (1 - 6.5e-4 * (kelvin - 288.15)) }
}

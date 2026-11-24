import CrucibleCore
import CrucibleEngine
import Foundation

/// What a fluid is to the flow and to heat at one temperature and pressure.
struct TunnelFluid: Equatable {
    /// kg/m³.
    let density: Double
    /// Pa s.
    let dynamicViscosity: Double
    /// W/(m K).
    let conductivity: Double
    /// J/(kg K) at constant pressure.
    let heatCapacity: Double
    /// m/s; infinite for a liquid, which the tunnel takes as incompressible: at its speeds water stays under Mach 0.1.
    let soundSpeed: Double

    var kinematicViscosity: Double { dynamicViscosity / density }
    var prandtl: Double { dynamicViscosity * heatCapacity / conductivity }
}

/// What fills the tunnel: air, or a liquid whose density, viscosity and heat properties have a source: water (`LiquidWater`), glycerin
/// (viscosity by Cheng 2008, Ind. Eng. Chem. Res. 47, 3285; density by Volk and Kähler 2018, Exp. Fluids 59, 75; heat by Incropera's
/// table A.5 at 300 K) or an engine oil by its SAE grade (`EngineOil`; conductivity of unused engine oil at 20 °C by Holman's table).
enum TunnelMedium: Equatable, Sendable {
    case air, water, glycerin
    case oil(EngineOil)

    static let all: [TunnelMedium] = [.air, .water, .glycerin] + EngineOil.grades.map(TunnelMedium.oil)

    init?(id: String) {
        guard let found = Self.all.first(where: { $0.id == id }) else { return nil }
        self = found
    }

    /// The choice's id in the tunnel's `medium`: an oil's is its grade in small letters, `oil_5w30`.
    var id: String {
        switch self {
        case .air: "air"
        case .water: "water"
        case .glycerin: "glycerin"
        case .oil(let oil): "oil_" + oil.grade.lowercased().replacingOccurrences(of: "-", with: "")
        }
    }

    var option: ChoiceOption {
        switch self {
        case .air: ChoiceOption(id: id, names: [.ru: ["воздух"], .uk: ["повітря"], .en: ["air"]])
        case .water: ChoiceOption(id: id, names: [.ru: ["вода"], .uk: ["вода"], .en: ["water"]])
        case .glycerin: ChoiceOption(id: id, names: [.ru: ["глицерин"], .uk: ["гліцерин"], .en: ["glycerin", "glycerol"]])
        case .oil(let oil):
            ChoiceOption(id: id, names: [.ru: ["масло \(oil.grade)"], .uk: ["олива \(oil.grade)", "масло \(oil.grade)"], .en: ["oil \(oil.grade)", "\(oil.grade) oil"]])
        }
    }

    /// K between which the liquid's numbers hold; air and oil have theirs at any temperature of the tunnel.
    private var liquid: ClosedRange<Double>? {
        switch self {
        case .water, .glycerin: 273.15...373.15
        case .air, .oil: nil
        }
    }

    /// The medium at `temperature` K and, for air, `pressure` Pa.
    func fluid(temperature: Double, pressure: Double) throws(TunnelError) -> TunnelFluid {
        if let liquid, !liquid.contains(temperature) { throw .notLiquid(medium: id, from: liquid.lowerBound, to: liquid.upperBound) }
        switch self {
        case .air:
            let air = Air(temperature: temperature, pressure: pressure)
            return TunnelFluid(
                density: air.density, dynamicViscosity: air.dynamicViscosity, conductivity: air.conductivity, heatCapacity: Air.heatCapacity,
                soundSpeed: air.soundSpeed)
        case .water:
            return TunnelFluid(
                density: LiquidWater.density(at: temperature), dynamicViscosity: LiquidWater.viscosity(at: temperature),
                conductivity: LiquidWater.conductivity(at: temperature), heatCapacity: LiquidWater.heatCapacity(at: temperature), soundSpeed: .infinity)
        case .glycerin:
            let celsius = temperature - 273.15
            return TunnelFluid(
                density: 1273 - 0.612 * celsius, dynamicViscosity: 12.1 * exp((celsius - 1233) * celsius / (9900 + 70 * celsius)), conductivity: 0.286,
                heatCapacity: 2427, soundSpeed: .infinity)
        case .oil(let oil):
            let (dynamic, kinematic) = (oil.viscosity(at: temperature), oil.kinematic(at: temperature))
            return TunnelFluid(density: dynamic / kinematic, dynamicViscosity: dynamic, conductivity: 0.145, heatCapacity: oil.heatCapacity, soundSpeed: .infinity)
        }
    }
}

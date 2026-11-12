import Foundation

/// A heat exchanger by the effectiveness–NTU method: the share of the most heat two streams could trade that they do trade, from the
/// number of transfer units UA/C_min and the ratio of their heat capacity rates, for each arrangement of the flows (Incropera and
/// DeWitt, Fundamentals of Heat and Mass Transfer, Table 11.3).
public enum EngineHeatExchanger {
    public enum Arrangement: String, CaseIterable, Sendable {
        case counterflow, parallel
        /// Crossflow with neither stream mixed across its passage, as a car's radiator.
        case crossflowUnmixed
        /// Crossflow with the stream of the larger capacity rate mixed and the other not.
        case crossflowMaxMixed
    }

    public static func effectiveness(ntu: Double, capacityRatio ratio: Double, arrangement: Arrangement) -> Double {
        guard ratio > 0 else { return 1 - exp(-ntu) }
        switch arrangement {
        case .counterflow:
            if abs(ratio - 1) < 1e-12 { return ntu / (1 + ntu) }
            let e = exp(-ntu * (1 - ratio))
            return (1 - e) / (1 - ratio * e)
        case .parallel:
            return (1 - exp(-ntu * (1 + ratio))) / (1 + ratio)
        case .crossflowUnmixed:
            return 1 - exp(pow(ntu, 0.22) / ratio * (exp(-ratio * pow(ntu, 0.78)) - 1))
        case .crossflowMaxMixed:
            return (1 - exp(-ratio * (1 - exp(-ntu)))) / ratio
        }
    }
}

/// A straight fin of constant thickness on a wall, its tip's loss counted by lengthening it half a thickness: tanh(mL)/(mL) with
/// m = √(2h/(k t)) (Incropera and DeWitt, §3.6).
public enum EngineFin {
    public static func efficiency(length: Double, thickness: Double, conductivity: Double, film: Double) -> Double {
        let reach = (2 * film / (conductivity * thickness)).squareRoot() * (length + thickness / 2)
        return reach < 1e-12 ? 1 : tanh(reach) / reach
    }
}

/// Heat a grey surface radiates to its surroundings: εσA(T⁴ − T_s⁴), σ of CODATA 2018.
public enum EngineRadiation {
    public static let stefanBoltzmann = 5.670374419e-8

    public static func emitted(area: Double, emissivity: Double, temperature: Double, sink: Double) -> Double {
        emissivity * stefanBoltzmann * area * (pow(temperature, 4) - pow(sink, 4))
    }

    /// K a surface of `area` and `emissivity` runs at to radiate `heat` W to surroundings at `sink` K: in space the only way out.
    public static func temperature(heat: Double, area: Double, emissivity: Double, sink: Double) -> Double {
        pow(heat / (emissivity * stefanBoltzmann * area) + pow(sink, 4), 0.25)
    }
}

/// The film of air flowing along a surface, W/(m²·K): Pohlhausen's laminar flat plate, Nu = 0.664 Re^½ Pr^⅓ over the length the air
/// runs along it, the air's viscosity by Sutherland and its conductivity by the U.S. Standard Atmosphere 1976's formula, both at the film
/// between surface and air, its heat capacity 1006 J/(kg·K) (Incropera and DeWitt, §7.2).
public enum EngineAirFilm {
    public static func coefficient(speed: Double, length: Double, surface: Double, air: (temperature: Double, pressure: Double)) -> Double {
        let film = (surface + air.temperature) / 2
        let viscosity = 1.458e-6 * pow(film, 1.5) / (film + 110.4)
        let conductivity = 2.64638e-3 * pow(film, 1.5) / (film + 245.4 * pow(10, -12 / film))
        let density = air.pressure / (287.05 * film), reynolds = density * speed * length / viscosity, prandtl = viscosity * 1006 / conductivity
        return 0.664 * reynolds.squareRoot() * pow(prandtl, 1.0 / 3) * conductivity / length
    }
}

/// A cylinder cooled by air over its fins: the bare wall between them and the fins at their efficiency shed its heat to the air.
public struct EngineFinnedWall: Equatable, Sendable {
    /// m² of bare wall between the fins, m² of fin faces, and each fin's height, thickness, m, and conductivity, W/(m·K).
    public var bareArea: Double
    public var finArea: Double
    public var finHeight: Double
    public var finThickness: Double
    public var conductivity: Double
    /// m the air runs along a fin.
    public var finChord: Double

    public init(bareArea: Double, finArea: Double, finHeight: Double, finThickness: Double, conductivity: Double, finChord: Double) {
        (self.bareArea, self.finArea, self.finHeight, self.finThickness, self.conductivity, self.finChord) = (bareArea, finArea, finHeight, finThickness, conductivity, finChord)
    }

    /// K the wall runs at to shed `heat` W to air at `speed` m/s and `air` K and Pa: the film taken at the wall's own temperature, so
    /// found by bisection between the air's and a thousand kelvin above it.
    public func temperature(heat: Double, speed: Double, air: (temperature: Double, pressure: Double)) -> Double {
        func shed(_ wall: Double) -> Double {
            let film = EngineAirFilm.coefficient(speed: speed, length: finChord, surface: wall, air: air)
            let fins = EngineFin.efficiency(length: finHeight, thickness: finThickness, conductivity: conductivity, film: film)
            return film * (bareArea + fins * finArea) * (wall - air.temperature)
        }
        var (low, high) = (air.temperature, air.temperature + 1000)
        for _ in 0..<200 {
            let middle = (low + high) / 2
            if shed(middle) < heat { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }
}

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
}

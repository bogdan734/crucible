import CrucibleChem

/// From fuel to wear (`docs/research/2026-11-12-fuels-note.md` §7). What is computed reaches the parts as loads and heat: the cylinder
/// pressure that comes and goes every cycle, and the gas the walls see. What has no formula worth printing is flagged here, by what the
/// fuel is made of.
public enum EngineWear {
    public static func flags(for fuel: ChemFuel) -> [String] {
        let made = Set(fuel.mixture.parts.filter { $0.share > 0 }.map(\.substance.name))
        var flags: [String] = []
        if made.contains("C12H23") || fuel.ratings.cetane != nil {
            flags.append("sulphur turns to acid in the oil over long runs: EN 590 allows 10 mg/kg (as remembered: не проверено)")
            flags.append(
                "the injection pump and injectors live on the fuel's own lubricity: EN 590 asks a wear scar of at most 460 µm in the HFRR test "
                    + "(as remembered: не проверено)")
        }
        if !made.isDisjoint(with: ["CH3OH", "C2H5OH"]) {
            flags.append("alcohols attack aluminium, zinc and some rubbers, and thin the oil when they get past the rings")
        }
        if fuel.state == .gas {
            flags.append("a dry gas leaves no film on the valve seats: they wear back (valve-seat recession) unless they are hardened")
        }
        if made.contains("H2") {
            flags.append("hydrogen embrittles high-strength steel, and any hot spot lights it: pre-ignition and backfire")
        }
        flags.append("knock breaks ring lands and erodes pistons: the bench keeps the spark back from it, and what an engine run into it suffers is not counted")
        return flags
    }

    /// The temperature of a wall on its gas side, K, and the heat that crosses it, W/m²: the gas's cycle-mean film and temperature,
    /// the wall's `thickness` (m) and `conductivity` (W/(m·K)), and the coolant's film and temperature in series,
    /// q = (T_g − T_c) / (1/h_g + t/k + 1/h_c), T_w = T_g − q/h_g.
    public static func wallTemperature(
        gasFilm: Double, gasTemperature: Double, coolantFilm: Double, coolantTemperature: Double, thickness: Double, conductivity: Double
    ) -> (wall: Double, flux: Double) {
        let flux = (gasTemperature - coolantTemperature) / (1 / gasFilm + thickness / conductivity + 1 / coolantFilm)
        return (gasTemperature - flux / gasFilm, flux)
    }
}

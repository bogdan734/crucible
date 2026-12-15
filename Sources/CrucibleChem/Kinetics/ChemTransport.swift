import Foundation

/// A gas's viscosity, conductivity and diffusion by kinetic theory, mixture-averaged, as Cantera's mixture-averaged model works them
/// (Kee, Coltrin and Glarborg, Chemically Reacting Flow, 2003, ch. 12), but from the theory at each temperature instead of
/// Cantera's polynomial fits to it. A species' viscosity is Chapman and Enskog's with Ω(2,2)* of its Lennard-Jones parameters and
/// dipole (`ChemCollisions`); a pair's binary diffusion with Ω(1,1)*, its diameter the mean of the two, its well depth their
/// geometric mean, both corrected where one is polar and the other not by its polarisability; a species' conductivity Warnatz's
/// sum of translational, rotational and inner parts, the rotation relaxing by Parker's law. The mixture's viscosity is Wilke's
/// mean, its conductivity the mean of the series and the parallel ones, each species' diffusion (1 − Y_k) over Σ X_j / D_jk.
public struct ChemTransport: Sendable {
    public let mechanism: ChemMechanism

    static let boltzmann = 1.380649e-23, avogadro = 6.02214076e26, permittivity = 8.8541878128e-12

    /// kg/kmol, and each species' diameter, m, well depth, J, rotational heat capacity over R, rotational relaxation number at 298 K.
    private let weights: [Double], diameters: [Double], depths: [Double], rotation: [Double], relaxation: [Double]
    /// Each pair's reduced mass, kg, diameter, m, well depth, J, and reduced dipole δ*.
    private let pairs: [[(mass: Double, diameter: Double, depth: Double, dipole: Double)]]
    private let collisions = ChemCollisions.monchickMason

    public init(_ mechanism: ChemMechanism) {
        self.mechanism = mechanism
        let species = mechanism.species
        let weights = mechanism.molarMasses
        let diameters = species.map { $0.transport.diameter * 1e-10 }, depths = species.map { $0.transport.wellDepth * Self.boltzmann }
        let dipoles = species.map { $0.transport.dipole * 1e-21 / 299_792_458 }, polarisabilities = species.map { $0.transport.polarizability * 1e-30 }
        pairs = species.indices.map { i in
            species.indices.map { j in
                var (diameter, depth) = ((diameters[i] + diameters[j]) / 2, (depths[i] * depths[j]).squareRoot())
                let dipole = (dipoles[i] * dipoles[j]).squareRoot(), reduced = 0.5 * dipole * dipole / (4 * .pi * Self.permittivity * depth * pow(diameter, 3))
                // A polar molecule meeting a nonpolar one induces a dipole in it: the pair's well deepens and its diameter shrinks.
                if (dipoles[i] > 0) != (dipoles[j] > 0) {
                    let (polar, other) = dipoles[i] > 0 ? (i, j) : (j, i)
                    let alpha = polarisabilities[other] / pow(diameters[other], 3)
                    let moment = dipoles[polar] / (4 * .pi * Self.permittivity * pow(diameters[polar], 3) * depths[polar]).squareRoot()
                    let xi = 1 + 0.25 * alpha * moment * moment * (depths[polar] / depths[other]).squareRoot()
                    (diameter, depth) = (diameter * pow(xi, -1.0 / 6), depth * xi * xi)
                }
                return (weights[i] * weights[j] / (Self.avogadro * (weights[i] + weights[j])), diameter, depth, reduced)
            }
        }
        (self.weights, self.diameters, self.depths) = (weights, diameters, depths)
        rotation = species.map { ["atom": 0, "linear": 1, "nonlinear": 1.5][$0.transport.geometry] ?? 1.5 }
        relaxation = species.map(\.transport.rotationalRelaxation)
    }

    /// Pa s of each species alone at `temperature` K.
    public func speciesViscosities(temperature: Double) -> [Double] {
        weights.indices.map { k in
            let reduced = Self.boltzmann * temperature / depths[k]
            return 5.0 / 16 * (Double.pi * weights[k] * Self.boltzmann * temperature / Self.avogadro).squareRoot()
                / (collisions.omega22(reduced, pairs[k][k].dipole) * .pi * diameters[k] * diameters[k])
        }
    }

    /// m²/s of each pair at `temperature` K and `pressure` Pa.
    public func binaryDiffusion(temperature: Double, pressure: Double) -> [[Double]] {
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: weights.count), count: weights.count)
        // A pair's diffusion is the same either way round.
        for i in weights.indices {
            for j in i..<weights.count {
                let value = binaryDiffusion(i, j, temperature: temperature, pressure: pressure)
                matrix[i][j] = value
                matrix[j][i] = value
            }
        }
        return matrix
    }

    /// W/(m K) of each species alone at `temperature` K.
    public func speciesConductivities(temperature: Double) throws(ChemError) -> [Double] {
        let viscosities = speciesViscosities(temperature: temperature)
        let diffusion = weights.indices.map { binaryDiffusion($0, $0, temperature: temperature, pressure: 1) }
        /// Parker's factor F(T*) = 1 + π^(3/2) / √T* (1/2 + 1/T*) + (π²/4 + 2) / T*.
        func parker(_ reduced: Double) -> Double { 1 + pow(.pi, 1.5) / reduced.squareRoot() * (0.5 + 1 / reduced) + (0.25 * .pi * .pi + 2) / reduced }
        var conductivities: [Double] = []
        for k in weights.indices {
            let capacity = try mechanism.species[k].thermo.heatCapacity(temperature) / NASA7.gasConstant
            let inner = weights[k] / (ChemKinetics.gasConstant * temperature) * diffusion[k] / viscosities[k]
            let a = 2.5 - inner, b = relaxation[k] * parker(Self.boltzmann * 298 / depths[k]) / parker(Self.boltzmann * temperature / depths[k])
                + 2 / Double.pi * (5.0 / 3 * rotation[k] + inner)
            let c = 2 / Double.pi * a / b
            let parts = 2.5 * (1 - c * rotation[k] / 1.5) * 1.5 + inner * (1 + c) * rotation[k] + inner * (capacity - 2.5 - rotation[k])
            conductivities.append(viscosities[k] / weights[k] * ChemKinetics.gasConstant * parts)
        }
        return conductivities
    }

    /// The mixture's viscosity, Pa s, conductivity, W/(m K), and each species' mixture-averaged diffusion coefficient, m²/s, at
    /// `temperature` K, `pressure` Pa and `moleFractions`.
    public func mixture(temperature: Double, pressure: Double, moleFractions x: [Double]) throws(ChemError) -> (viscosity: Double, conductivity: Double, diffusion: [Double]) {
        (viscosity(temperature: temperature, moleFractions: x), try conductivity(temperature: temperature, moleFractions: x), diffusion(temperature: temperature, pressure: pressure, moleFractions: x))
    }

    /// Pa s of the mixture, by Wilke's mean.
    public func viscosity(temperature: Double, moleFractions x: [Double]) -> Double {
        let viscosities = speciesViscosities(temperature: temperature)
        var viscosity = 0.0
        for k in x.indices where x[k] > 0 {
            var weighted = 0.0
            for j in x.indices where x[j] > 0 {
                let ratio = 1 + (viscosities[k] / viscosities[j]).squareRoot() * pow(weights[j] / weights[k], 0.25)
                weighted += x[j] * ratio * ratio / (8 * (1 + weights[k] / weights[j])).squareRoot()
            }
            viscosity += x[k] * viscosities[k] / weighted
        }
        return viscosity
    }

    /// W/(m K) of the mixture: the mean of the parallel and the series sums of the species'.
    public func conductivity(temperature: Double, moleFractions x: [Double]) throws(ChemError) -> Double {
        let conductivities = try speciesConductivities(temperature: temperature)
        let parallel = zip(x, conductivities).map(*).reduce(0, +), series = 1 / zip(x, conductivities).map { $0 / $1 }.reduce(0, +)
        return 0.5 * (parallel + series)
    }

    /// m²/s of each species into the rest of the mixture: (1 − Y_k) over Σ X_j / D_jk.
    public func diffusion(temperature: Double, pressure: Double, moleFractions x: [Double]) -> [Double] {
        let binary = binaryDiffusion(temperature: temperature, pressure: pressure)
        let mean = zip(x, weights).map(*).reduce(0, +)
        return x.indices.map { k -> Double in
            let sum = x.indices.reduce(0) { $1 == k ? $0 : $0 + x[$1] / binary[$1][k] }
            return sum <= 0 ? binary[k][k] : (mean - x[k] * weights[k]) / (mean * sum)
        }
    }

    /// m²/s of the pair `i`, `j` at `temperature` K and `pressure` Pa.
    private func binaryDiffusion(_ i: Int, _ j: Int, temperature: Double, pressure: Double) -> Double {
        let pair = pairs[i][j], reduced = Self.boltzmann * temperature / pair.depth
        return 3.0 / 16 * (2 * Double.pi / pair.mass).squareRoot() * pow(Self.boltzmann * temperature, 1.5)
            / (.pi * pair.diameter * pair.diameter * collisions.omega11(reduced, pair.dipole)) / pressure
    }
}

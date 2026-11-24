import Foundation

/// What OpenFOAM's rhoCentralFoam needs to carry a perfect gas without viscosity: Kurganov and Tadmor's central fluxes with van Leer's
/// limiter, explicit in time, and the gas by its molar mass and ratio of heats.
enum FoamCompressible {
    /// J/(kmol K), as OpenFOAM has it.
    static let universalGasConstant = 8314.46261815324

    static let schemes = """
        fluxScheme Kurganov;
        ddtSchemes { default Euler; }
        gradSchemes { default Gauss linear; }
        divSchemes { default none; div(tauMC) Gauss linear; }
        laplacianSchemes { default Gauss linear corrected; }
        interpolationSchemes { default linear; reconstruct(rho) vanLeer; reconstruct(U) vanLeerV; reconstruct(T) vanLeer; }
        snGradSchemes { default corrected; }
        """

    /// The same with a time step of each cell's own, for a flow marched until it stands still.
    static let steadySchemes = schemes.replacingOccurrences(of: "ddtSchemes { default Euler; }", with: "ddtSchemes { default localEuler; }")

    static let solution = """
        solvers
        {
            "(rho|rhoU|rhoE)" { solver diagonal; }
            U { solver smoothSolver; smoother GaussSeidel; nSweeps 2; tolerance 1e-09; relTol 0.01; }
            "(h|e)" { $U; tolerance 1e-10; relTol 0; }
        }
        """

    /// J/(kg K) of a gas of `molarMass` kg/kmol.
    static func gasConstant(molarMass: Double) -> Double { universalGasConstant / molarMass }

    /// The gas as OpenFOAM's dictionary: perfect, its heat capacity γ R / (γ − 1) constant, without viscosity.
    static func thermo(molarMass: Double, gamma: Double) -> String {
        String(format: """
            thermoType { type hePsiThermo; mixture pureMixture; transport const; thermo hConst; equationOfState perfectGas; specie specie; energy sensibleInternalEnergy; }
            mixture
            {
                specie { molWeight %.12g; }
                thermodynamics { Cp %.12g; Hf 0; }
                transport { mu 0; Pr 1; }
            }
            """, molarMass, gamma / (gamma - 1) * gasConstant(molarMass: molarMass))
    }
}

import Foundation

/// What OpenFOAM's simpleFoam needs for the steady flows of the wind and its sources on the wedge meshes: its run, its schemes and its
/// solvers.
enum FoamIncompressible {
    /// The run: `iterations` of it, the last one written as text; `more` is added as it is, as the libraries a case loads.
    static func control(iterations: Int, more: String = "") -> String {
        """
        application simpleFoam;
        startFrom startTime;
        startTime 0;
        stopAt endTime;
        endTime \(iterations);
        deltaT 1;
        writeControl timeStep;
        writeInterval \(iterations);
        writeFormat ascii;
        writePrecision 10;
        timeFormat general;
        timePrecision 10;
        runTimeModifiable false;
        \(more)
        """
    }

    /// Second order for the velocity, limited for the turbulence.
    static let schemes = """
        ddtSchemes { default steadyState; }
        gradSchemes { default Gauss linear; grad(U) cellLimited Gauss linear 1; }
        divSchemes
        {
            default none;
            div(phi,U) bounded Gauss linearUpwind grad(U);
            div(phi,k) bounded Gauss limitedLinear 1;
            div(phi,epsilon) bounded Gauss limitedLinear 1;
            div(phi,omega) bounded Gauss limitedLinear 1;
            div((nuEff*dev2(T(grad(U))))) Gauss linear;
        }
        laplacianSchemes { default Gauss linear corrected; }
        interpolationSchemes { default linear; }
        snGradSchemes { default corrected; }
        wallDist { method meshWave; }
        """

    /// The solvers, and how fast the flow is let to change between iterations: at once for a stream that is there from the start,
    /// `gently` for one that a jet has to set going in still air, which else blows up in its first iterations. The run is not let
    /// to stop before its last iteration, however settled: a fan's source tells its flow only with the last one.
    static func solution(gently: Bool) -> String {
        """
        solvers
        {
            p { solver GAMG; smoother GaussSeidel; tolerance 1e-9; relTol 0.01; }
            "(U|k|epsilon|omega)" { solver smoothSolver; smoother symGaussSeidel; tolerance 1e-10; relTol 0.1; }
        }
        SIMPLE { nNonOrthogonalCorrectors 0; consistent \(gently ? "no" : "yes"); }
        relaxationFactors { \(gently ? "fields { p 0.3; } equations { U 0.6; \".*\" 0.5; }" : "equations { U 0.9; \".*\" 0.8; }") }
        """
    }
}

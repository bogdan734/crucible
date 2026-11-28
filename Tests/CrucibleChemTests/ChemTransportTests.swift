import Foundation
import Testing

@testable import CrucibleChem

/// Kinetic theory's transport for GRI-Mech 3.0's species against Cantera's mixture-averaged model, which fits the same theory with
/// polynomials in the temperature.
@Suite struct ChemTransportTests {
    private struct Ruler: Decodable {
        struct State: Decodable {
            let temperature: Double, pressure: Double, viscosity: Double, conductivity: Double
            let moleFractions: [String: Double], speciesViscosities: [String: Double], mixtureDiffusion: [String: Double]
        }
        let transport: [State]
    }

    private static func ruler() throws -> Ruler {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try JSONDecoder().decode(Ruler.self, from: Data(contentsOf: root.appending(path: "Validation/refs/cantera_gri30.json")))
    }

    @Test func theCollisionIntegralsAreMonchickAndMasons() {
        // Read straight from the tables at their own points; between them, smooth; a dipole raises Ω(2,2)* at low temperatures.
        let collisions = ChemCollisions.monchickMason
        #expect(abs(collisions.omega22(1, 0) - 1.5929) < 1e-12 && abs(collisions.omega22(10, 0) - 0.82435) < 1e-12)
        #expect(abs(collisions.omega22(1, 1) - 1.838) < 0.01 && collisions.omega22(1.05, 0) < collisions.omega22(1, 0))
        #expect(abs(collisions.omega22(5, 0) / collisions.astar(5, 0) - collisions.omega11(5, 0)) < 1e-12)
    }

    @Test func everySpeciesViscosityAndTheMixturesTransportAreCanterasFits() throws {
        // At four states, from a cold methane and air to a hydrogen flame at 2000 K, against Cantera's polynomial fits to the same
        // theory: each species' viscosity within 0.2 %, the mixture's viscosity within 0.01 % and its conductivity within 0.4 %,
        // each present species' mixture-averaged diffusion coefficient within 0.05 %.
        let transport = ChemTransport(.gri30), names = ChemMechanism.gri30.species.map(\.name)
        for state in try Self.ruler().transport {
            let fractions = names.map { state.moleFractions[$0] ?? 0 }
            let viscosities = transport.speciesViscosities(temperature: state.temperature)
            for (index, name) in names.enumerated() {
                let theirs = state.speciesViscosities[name] ?? .nan
                #expect(abs(viscosities[index] / theirs - 1) < 0.002, "\(state.temperature) K \(name): \(viscosities[index]) against \(theirs)")
            }
            let mixture = try transport.mixture(temperature: state.temperature, pressure: state.pressure, moleFractions: fractions)
            #expect(abs(mixture.viscosity / state.viscosity - 1) < 1e-4 && abs(mixture.conductivity / state.conductivity - 1) < 0.004, "\(state.temperature) K: \(mixture.viscosity) \(mixture.conductivity)")
            for (index, name) in names.enumerated() where (state.moleFractions[name] ?? 0) > 0 {
                let theirs = state.mixtureDiffusion[name] ?? .nan
                #expect(abs(mixture.diffusion[index] / theirs - 1) < 5e-4, "\(state.temperature) K \(name): \(mixture.diffusion[index]) against \(theirs)")
            }
        }
    }
}

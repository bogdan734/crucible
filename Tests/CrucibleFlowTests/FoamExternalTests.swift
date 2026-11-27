import Foundation
import Testing
import simd

@testable import CrucibleFlow

private let foamIsThere = FoamEngine.isAvailable()

/// Air past a solid with OpenFOAM: the surface cut out of a box of cubes by snappyHexMesh, the flow by simpleFoam, the coefficients
/// by forceCoeffs. Waits for `vendor/openfoam/OpenFOAM-v2606.app`.
@Suite(.serialized, .enabled(if: foamIsThere, "vendor/openfoam/OpenFOAM-v2606.app is not installed")) struct FoamExternalTests {
    @Test func aSphereAtRe100DragsAsMeasured() async throws {
        // D 0.1 m at 1 m/s in air of ν 1e-3 m²/s: Re 100, steady and laminar. Measured, and by Schiller and Naumann's fit to the
        // standard drag curve, Cd = 24/Re (1 + 0.15 Re^0.687) = 1.093; held within 3 % on a coarse mesh (1.074 now, 128 000 cells),
        // the lift and side force nil.
        let diameter = 0.1
        let setup = FoamExternal.Setup(
            surface: FoamSurface.sphere(radius: diameter / 2, subdivisions: 4), speed: 1, viscosity: 1e-3, flow: .laminar,
            low: [-5 * diameter, -6 * diameter, -6 * diameter], high: [15 * diameter, 6 * diameter, 6 * diameter], air: [-4 * diameter, 1e-3, 1e-3],
            cell: diameter / 3, surfaceLevel: 3, near: (low: [-diameter, -diameter, -diameter], high: [4 * diameter, diameter, diameter], level: 2), layers: 0,
            area: Double.pi / 4 * diameter * diameter, length: diameter, iterations: 600, processes: 4)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-sphere-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamExternal(setup).solve(engine: FoamEngine(), in: directory, timeout: 900)
        let expected = 24.0 / 100 * (1 + 0.15 * pow(100, 0.687))
        #expect(abs(found.drag / expected - 1) < 0.03, "\(found)")
        #expect(abs(found.lift) < 0.02 && abs(found.side) < 0.02 && found.dragSwing < 0.01 && found.cells > 50_000, "\(found)")
    }

    @Test func theInflowsEddyViscosityIsTheRatioAsked() throws {
        // The Ahmed body's inflow: 0.2 % of 60 m/s gives k = 1.5 (0.12)^2 = 0.0216 m2/s2, and omega sets the eddy viscosity k / omega
        // at ten times the air's 1.46e-5 m2/s.
        let files = FoamExternal(FoamAhmed.setup(surface: FoamSurface.sphere(radius: 0.1, subdivisions: 1), processes: 1, iterations: 1)).caseFiles().files
        func inside(_ name: String) throws -> Double {
            let text = try #require(files["0/\(name)"])
            let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("internalField") })
            return try #require(Double(line.split(separator: " ").last?.dropLast() ?? ""))
        }
        let (k, omega) = (try inside("k"), try inside("omega"))
        #expect(abs(k - 0.0216) < 1e-12 && abs(k / omega / 1.46e-5 - 10) < 1e-9, "k \(k), omega \(omega)")
    }

    @Test func theSchemesKeepAShearLayerSharp() throws {
        // Fully limited gradients and upwind k and ω let the Ahmed body's 35° slant reattach (Cd 0.42 against 0.26 measured).
        let files = FoamExternal(FoamAhmed.setup(surface: FoamSurface.sphere(radius: 0.1, subdivisions: 1), processes: 1, iterations: 1)).caseFiles().files
        let schemes = try #require(files["system/fvSchemes"]), solution = try #require(files["system/fvSolution"])
        #expect(schemes.contains("grad(U) cellLimited Gauss linear 0.5;"))
        #expect(schemes.contains("div(phi,k) bounded Gauss limitedLinear 1;") && schemes.contains("div(phi,omega) bounded Gauss limitedLinear 1;"))
        #expect(solution.contains("relaxationFactors { equations { U 0.7; \".*\" 0.7; } }"))
    }

    @Test func theAhmedBodyBlocksUnderAHundredthOfItsTunnel() {
        // With the slip walls 1.5 m off the body blocked 2.5 % of the tunnel, and the squeezed air raised its drag 2.5 % over the
        // drag with the walls 2.5 m off (0.9 %): 0.3187 against 0.3101 at 35°, 0.3212 against 0.3135 at 25°.
        let setup = FoamAhmed.setup(surface: "", processes: 1, iterations: 1)
        let blocked = setup.area / ((setup.high.y - setup.low.y) * (setup.high.z - setup.low.z))
        #expect(blocked < 0.01, "\(blocked)")
    }

    @Test func theAhmedBodysWakeIsCutFiner() throws {
        // The Ahmed body's drag is its wake's: with the air behind its slant and base, from 0.75 to 1.75 m, cut to 6.25 mm where the box
        // round the body has 12.5 mm, the drag at 25° fell from 0.3104 to 0.3019 and at 35° from 0.3102 to 0.2945 (Ahmed measured 0.285
        // and 0.26). A setup that names no wake cuts no such box.
        let ahmed = FoamAhmed.setup(surface: FoamSurface.sphere(radius: 0.1, subdivisions: 1), processes: 1, iterations: 1)
        let mesh = try #require(FoamExternal(ahmed).caseFiles().files["system/snappyHexMeshDict"])
        #expect(mesh.contains("wake { type searchableBox; min (0.75 -0.3 0.0); max (1.75 0.3 0.45); }"), "\(mesh)")
        #expect(mesh.contains("near { mode inside; levels ((1e15 3)); } wake { mode inside; levels ((1e15 4)); }"), "\(mesh)")
        var plain = ahmed
        plain.wake = nil
        let other = try #require(FoamExternal(plain).caseFiles().files["system/snappyHexMeshDict"])
        #expect(!other.contains("wake") && other.contains("refinementRegions { near { mode inside; levels ((1e15 3)); } }"), "\(other)")
    }

    @Test func aMovingFloorRunsWithTheAir() throws {
        // On a moving road the floor goes at the air's speed; a fixed one holds the air still; without one the tunnel's bottom slips.
        func floor(_ floor: FoamExternal.Floor) throws -> String {
            let setup = FoamAhmed.setup(surface: FoamSurface.sphere(radius: 0.1, subdivisions: 1), processes: 1, iterations: 1)
            var changed = setup
            changed.floor = floor
            return try #require(FoamExternal(changed).caseFiles().files["0/U"])
        }
        #expect(try floor(.moving).contains("floor { type fixedValue; value uniform (60.0 0.0 0.0); }"))
        #expect(try floor(.fixed).contains("floor { type noSlip; }"))
        #expect(try !floor(.none).contains("floor"))
        // Told the road's own velocity, as under a car in a crosswind, the floor goes with that.
        var crosswind = FoamAhmed.setup(surface: FoamSurface.sphere(radius: 0.1, subdivisions: 1), processes: 1, iterations: 1)
        (crosswind.floor, crosswind.roadVelocity) = (.moving, [2.5, -4.25, 0])
        #expect(try #require(FoamExternal(crosswind).caseFiles().files["0/U"]).contains("floor { type fixedValue; value uniform (2.5 -4.25 0.0); }"))
    }

    @Test func aWindWithAProfileComesInByTheAtmospheresConditions() throws {
        // 8 m/s at 10 m over grass of z₀ = 0.03 m: the velocity, k and ω come in by OpenFOAM's atmospheric boundary layer, the floor
        // is rough by its roughness length, and the case loads the atmosphere's library. The air starts with the wind's own
        // turbulence: u* = 8 · 0.4 / ln(10.03 / 0.03) = 0.5506 m/s, k = u*² / 0.3 = 1.0104 m²/s², ω at 10 m = u* / (0.3 · 0.4 · 10.03).
        var setup = FoamAhmed.setup(surface: FoamSurface.sphere(radius: 0.1, subdivisions: 1), processes: 1, iterations: 1)
        (setup.floor, setup.wind) = (.fixed, WindProfile(speed: 8, height: 10, roughness: 0.03))
        let files = FoamExternal(setup).caseFiles().files
        let profile = "flowDir (1 0 0); zDir (0 0 1); Uref 8.0; Zref 10.0; z0 uniform 0.03; d uniform 0; kappa 0.4; Cmu 0.09;"
        #expect(try #require(files["0/U"]).contains("inlet { type atmBoundaryLayerInletVelocity; \(profile) value uniform (0 0 0); }"), "\(files["0/U"] ?? "")")
        let (energy, rate) = (try #require(files["0/k"]), try #require(files["0/omega"]))
        #expect(energy.contains("inlet { type atmBoundaryLayerInletK; \(profile) value uniform 0; }") && rate.contains("inlet { type atmBoundaryLayerInletOmega; \(profile) value uniform 0; }"))
        func inside(_ text: String) throws -> Double {
            let line = try #require(text.split(separator: "\n").first { $0.contains("internalField") })
            return try #require(Double(line.split(separator: " ").last?.dropLast() ?? ""))
        }
        let (k, omega) = (try inside(energy), try inside(rate))
        #expect(abs(k - 1.010431303954239) < 1e-12 && abs(omega - 0.4574375843254685) < 1e-12, "k \(k), omega \(omega)")
        #expect(try #require(files["0/nut"]).contains("floor { type atmNutkWallFunction; kappa 0.4; Cmu 0.09; z0 uniform 0.03; value uniform 0; }"))
        #expect(try #require(files["system/controlDict"]).contains("libs (atmosphericModels);"))
        // The same stream at every height: none of that.
        setup.wind = nil
        let plain = FoamExternal(setup).caseFiles().files
        #expect(try #require(plain["0/U"]).contains("inlet { type fixedValue; value uniform (60.0 0.0 0.0); }") && plain["0/k"]?.contains("atmBoundaryLayer") == false)
        #expect(plain["0/nut"]?.contains("atmNutkWallFunction") == false && plain["system/controlDict"]?.contains("atmosphericModels") == false)
    }
}

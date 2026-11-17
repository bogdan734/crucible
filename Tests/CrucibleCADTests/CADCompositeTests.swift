import Foundation
import Testing

@testable import CrucibleCAD

/// A composite from its fibre or particles and its matrix: the port against the prototype's file, the bounds' own identities, and the
/// card it makes for the studies.
@Suite struct CADCompositeTests {
    /// Whether both are there and agree to `tolerance` of the second.
    private func close(_ ours: Double?, _ theirs: Double?, _ tolerance: Double = 1e-9) -> Bool {
        guard let ours, let theirs else { return false }
        return abs(ours - theirs) <= tolerance * max(abs(theirs), 1e-300)
    }

    private static let glass = CADConstituent(name: "E-glass", youngs: 72e9, poisson: 0.22, density: 2540, expansion: 5.0e-6, conductivity: 1.0, specificHeat: 800, source: "test")
    private static let epoxy = CADConstituent(name: "epoxy", youngs: 3.5e9, poisson: 0.35, density: 1200, expansion: 55e-6, conductivity: 0.2, specificHeat: 1100, source: "test")
    private static let carbon = CADConstituent(
        name: "carbon", youngs: 230e9, transverseYoungs: 15e9, poisson: 0.20, shear: 15e9, density: 1760, expansion: -0.5e-6, transverseExpansion: 10e-6, conductivity: 10,
        transverseConductivity: 2, specificHeat: 710, source: "test")

    private func reference() throws -> [String: [String: Any]] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/composite.json")
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(file["cases"] as? [String: [String: Any]])
    }

    @Test func thePortGivesThePrototypesLayers() throws {
        // Glass and carbon in epoxy at 0.60, and glass with 2 % of voids: the layer and the quasi-isotropic laminate, number for number.
        let cases = try reference()
        for (name, fibre, voids) in [("glass in epoxy, 0.60", Self.glass, 0.0), ("carbon in epoxy, 0.60", Self.carbon, 0.0), ("glass in epoxy, 0.60, voids 0.02", Self.glass, 0.02)] {
            let expected = try #require(cases[name]), layer = try #require(expected["lamina"] as? [String: Double]), plate = try #require(expected["quasiIsotropic"] as? [String: Double])
            let composite = try CADComposite(fibre: fibre, matrix: Self.epoxy, share: 0.6, voids: voids), ours = composite.lamina
            #expect(close(composite.density, layer["density"]) && close(composite.fibreMassShare, layer["fibreMassShare"]) && close(composite.specificHeat, layer["cp"]), "\(name)")
            let pairs: [(Double?, String)] = [
                (ours.youngsAlong, "E1"), (ours.youngsAcross, "E2"), (ours.youngsAcrossLower, "E2lower"), (ours.poisson, "nu12"), (ours.shear, "G12"), (ours.shearLower, "G12lower"),
                (ours.expansionAlong, "alpha1"), (ours.expansionAcross, "alpha2"), (ours.conductivityAlong, "k1"), (ours.conductivityAcross, "k2"),
            ]
            for (value, key) in pairs { #expect(close(value, layer[key]), "\(name) \(key)") }
            let laminate = composite.quasiIsotropic
            #expect(close(laminate.youngs, plate["E"]) && close(laminate.poisson, plate["nu"]), "\(name)")
            #expect(close(laminate.expansion, plate["alpha"]) && close(laminate.conductivity, plate["k"]), "\(name)")
            // In its plane the laminate is isotropic: its shear modulus, the invariant U5, is E/(2(1 + ν)).
            #expect(close(laminate.youngs / (2 * (1 + laminate.poisson)), plate["G"], 1e-12), "\(name)")
        }
    }

    @Test func thePortGivesThePrototypesParticles() throws {
        // Glass beads at 0.30 in epoxy: Hashin and Shtrikman's lower pair with the upper modulus beside it, inside Reuss and Voigt.
        let cases = try reference(), expected = try #require(cases["glass beads in epoxy, 0.30"])
        let lower = try #require(expected["lower"] as? [String: Double]), upper = try #require(expected["upper"] as? [String: Double])
        let beads = try CADComposite(fibre: Self.glass, matrix: Self.epoxy, share: 0.3), solid = beads.particulate
        #expect(close(solid.youngs, lower["E"]) && close(solid.poisson, lower["nu"]) && close(solid.youngsUpper, upper["E"]))
        #expect(close(beads.density, expected["density"] as? Double))
        let reuss = try #require(expected["reussE"] as? Double), voigt = try #require(expected["voigtE"] as? Double)
        let top = try #require(solid.youngsUpper)
        #expect(reuss < solid.youngs && solid.youngs < top && top < voigt)
        // The same bounds whichever of the two is called the particles: the shares exchanged with the names.
        let turned = try CADComposite(fibre: Self.epoxy, matrix: Self.glass, share: 0.7).particulate
        #expect(close(turned.youngs, solid.youngs) && close(turned.youngsUpper, solid.youngsUpper))
    }

    @Test func theBoundsMeetWhereTheoryMakesThem() throws {
        // Equal shear moduli: Hill's exact case, the two bounds one. No particles, or nothing but particles: the matrix, the particles.
        let stiff = CADConstituent(name: "stiff", youngs: 2 * Self.epoxy.youngs / (2 * (1 + Self.epoxy.poisson)) * 1.2, poisson: 0.2, density: 2000, source: "test")
        let equal = try CADComposite(fibre: stiff, matrix: Self.epoxy, share: 0.4).particulate
        #expect(close(equal.youngs, equal.youngsUpper, 1e-12))
        let cases = try reference(), expected = try #require(cases["equal shear moduli, 0.40"]?["lower"] as? [String: Double])
        #expect(close(equal.youngs, expected["E"]) && close(equal.poisson, expected["nu"]))
        for (share, part) in [(0.0, Self.epoxy), (1.0, Self.glass)] {
            let whole = try CADComposite(fibre: Self.glass, matrix: Self.epoxy, share: share).particulate
            #expect(close(whole.youngs, part.youngs) && close(whole.poisson, part.poisson) && close(whole.youngsUpper, part.youngs))
            #expect(close(whole.conductivity, part.conductivity) && close(whole.expansion, part.expansion))
            let layer = try CADComposite(fibre: Self.glass, matrix: Self.epoxy, share: share).lamina
            #expect(close(layer.youngsAlong, part.youngs) && close(layer.youngsAcross, part.youngs) && close(layer.shear, part.youngs / (2 * (1 + part.poisson))))
        }
        // Halpin and Tsai between its limits: ξ → 0 the lower bound, ξ → ∞ the rule of mixtures.
        let low = CADComposite.halpinTsai(fibre: 72e9, matrix: 3.5e9, share: 0.6, xi: 1e-9), high = CADComposite.halpinTsai(fibre: 72e9, matrix: 3.5e9, share: 0.6, xi: 1e9)
        #expect(close(low, 1 / (0.6 / 72e9 + 0.4 / 3.5e9), 1e-6) && close(high, 0.6 * 72e9 + 0.4 * 3.5e9, 1e-6))
    }

    @Test func particlesConductAsMaxwellSaidAndGrowAsLevinSaid() throws {
        // Glass beads at 0.30 in epoxy. Maxwell's spheres in a matrix, k = k_m (k_p + 2 k_m + 2 φ (k_p − k_m)) / (k_p + 2 k_m − φ (k_p − k_m));
        // Levin's expansion from the bulk modulus, here the bound of spheres each coated by matrix, the lower.
        let beads = try CADComposite(fibre: Self.glass, matrix: Self.epoxy, share: 0.3).particulate
        let (km, kp, phi) = (0.2, 1.0, 0.3)
        #expect(close(beads.conductivity, km * (kp + 2 * km + 2 * phi * (kp - km)) / (kp + 2 * km - phi * (kp - km)), 1e-12))
        func bulk(_ part: CADConstituent) -> Double { part.youngs / (3 * (1 - 2 * part.poisson)) }
        let (bm, bp, gm) = (bulk(Self.epoxy), bulk(Self.glass), Self.epoxy.youngs / (2 * (1 + Self.epoxy.poisson)))
        let coated = bm + phi / (1 / (bp - bm) + 3 * (1 - phi) / (3 * bm + 4 * gm))
        #expect(close(beads.expansion, 55e-6 + (5e-6 - 55e-6) * (1 / coated - 1 / bm) / (1 / bp - 1 / bm), 1e-12))
    }

    @Test func sharesByMassAndByVolumeAgree() throws {
        // 76.05 % of glass by mass in epoxy is 60 % by volume; with 2 % of voids the fibre has 58.8 % of the volume.
        let composite = try CADComposite(fibre: Self.glass, matrix: Self.epoxy, share: 0.6)
        #expect(abs(composite.fibreMassShare - 0.7605) < 5e-5)
        #expect(close(CADComposite.volumeShare(massShare: composite.fibreMassShare, fibreDensity: 2540, matrixDensity: 1200), 0.6))
        #expect(close(CADComposite.volumeShare(massShare: composite.fibreMassShare, fibreDensity: 2540, matrixDensity: 1200, voids: 0.02), 0.6 * 0.98))
    }

    @Test func whatCannotBeACompositeIsRefused() {
        #expect(throws: CADComposite.Problem("the shares of the fibre and of the voids must be 0 or more and together 1 at most")) {
            try CADComposite(fibre: Self.glass, matrix: Self.epoxy, share: 0.99, voids: 0.02)
        }
        #expect(throws: CADComposite.Problem("the shares of the fibre and of the voids must be 0 or more and together 1 at most")) {
            try CADComposite(fibre: Self.glass, matrix: Self.epoxy, share: -0.1)
        }
        let soft = CADConstituent(name: "rubber", youngs: 1e7, poisson: 0.5, density: 1100, source: "test")
        #expect(throws: CADComposite.Problem("rubber needs a positive modulus and density and a Poisson's ratio between -1 and 0.5")) {
            try CADComposite(fibre: Self.glass, matrix: soft, share: 0.3)
        }
    }
}

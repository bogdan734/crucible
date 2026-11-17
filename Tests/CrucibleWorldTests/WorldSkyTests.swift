import Foundation
import Testing
import simd

@testable import CrucibleWorld

/// The sky by single scattering: the air's depth straight up, a blue noon whiter toward the horizon, a red sunset, night under a
/// deep Sun, and the glowing limb seen from orbit.
@Suite struct WorldSkyTests {
    private let degree = Double.pi / 180

    /// A unit direction `elevation`° above the horizon and `azimuth`° round from the x axis toward the y axis.
    private func direction(elevation: Double, azimuth: Double = 0) -> SIMD3<Double> {
        SIMD3(cos(elevation * degree) * cos(azimuth * degree), cos(elevation * degree) * sin(azimuth * degree), sin(elevation * degree))
    }

    @Test func straightUpTheAirDimsTheSunByItsWholeDepth() {
        // Vertically each layer's depth is its own: β H for the molecules (less what lies above 100 km) and for the aerosol, the ozone
        // layer's 15 km times its peak.
        let up = WorldSky.transmittance(height: 0, toward: SIMD3(0, 0, 1), steps: 4000)
        let molecules: SIMD3<Double> = SIMD3(5.802e-6, 13.558e-6, 33.1e-6) * (8000 * (1 - Foundation.exp(-100_000.0 / 8000)))
        let ozone: SIMD3<Double> = SIMD3(0.650e-6, 1.881e-6, 0.085e-6) * 15_000
        let depth = molecules + SIMD3(repeating: 4.40e-6 * 1200) + ozone
        let expected = SIMD3(Foundation.exp(-depth.x), Foundation.exp(-depth.y), Foundation.exp(-depth.z))
        #expect(simd_reduce_max(abs(up - expected)) < 1e-4, "\(up) \(expected)")
        // Below the horizon the Earth is in the way; above the air nothing dims it.
        #expect(WorldSky.transmittance(height: 0, toward: direction(elevation: -1)) == .zero)
        #expect(WorldSky.transmittance(height: 400_000, toward: direction(elevation: 5)) == SIMD3(repeating: 1))
        // Low, through more air, it is redder.
        let low = WorldSky.transmittance(height: 0, toward: direction(elevation: 5))
        #expect(low.z / low.x < up.z / up.x && low.x < up.x)
    }

    @Test func theAirThinsUpwardAndTheOzoneLiesRound25km() {
        // Molecules and aerosol thin by their scale heights; ozone rises from nothing at 10 km to its peak at 25 km and is gone at 40.
        func expected(_ z: Double, ozone share: Double) -> SIMD3<Double> {
            SIMD3(5.802e-6, 13.558e-6, 33.1e-6) * Foundation.exp(-z / 8000) + SIMD3(repeating: 4.40e-6 * Foundation.exp(-z / 1200))
                + SIMD3(0.650e-6, 1.881e-6, 0.085e-6) * share
        }
        for (z, share) in [(0.0, 0.0), (10_000, 0), (17_500, 0.5), (25_000, 1), (32_500, 0.5), (40_000, 0), (60_000, 0)] {
            #expect(simd_reduce_max(abs(WorldSky.extinction(at: z) - expected(z, ozone: share))) < 1e-15, "\(z)")
        }
    }

    @Test func fromOrbitTheAirLooksAsFromItsTop() {
        // Above the air nothing scatters: looking down from 400 km is looking down from the air's top.
        let sun = direction(elevation: 45), down = SIMD3(0.0, 0, -1)
        let orbit = WorldSky.radiance(view: down, sun: sun, height: 400_000), top = WorldSky.radiance(view: down, sun: sun, height: 99_999)
        #expect(simd_reduce_max(abs(orbit / top - 1)) < 1e-3, "\(orbit) \(top)")
    }

    @Test func theDaySkyIsBlueAndWhiterTowardTheHorizon() {
        // The Sun 45° up: overhead the sky is blue; low on the side away from the Sun, through more air, brighter and whiter.
        let sun = direction(elevation: 45)
        let zenith = WorldSky.radiance(view: SIMD3(0, 0, 1), sun: sun, height: 0)
        let low = WorldSky.radiance(view: direction(elevation: 5, azimuth: 180), sun: sun, height: 0)
        #expect(zenith.z > 2.5 * zenith.x, "\(zenith)")
        #expect(low.z / low.x < zenith.z / zenith.x && low.x > zenith.x, "\(low) \(zenith)")
    }

    /// Light scattered once toward an eye on the ground looking along `view` with the Sun along `sun`, both well above the horizon,
    /// as a flat Earth would give it: for each scatterer ∫ σ(z) P(Θ) e^(−τ(0, z) / μ) e^(−τ(z, top) / μ₀) dz / μ, μ and μ₀ the sines
    /// of the view's and the Sun's elevations, in steps of a metre.
    private func flat(view: SIMD3<Double>, sun: SIMD3<Double>) -> SIMD3<Double> {
        let cosine = dot(view, sun), g = 0.8
        let rayleighPhase = 3 / (16 * Double.pi) * (1 + cosine * cosine)
        let miePhase = 3 / (8 * Double.pi) * (1 - g * g) * (1 + cosine * cosine) / ((2 + g * g) * pow(1 + g * g - 2 * g * cosine, 1.5))
        let (steps, top) = (100_000, 100_000.0)
        let dz = top / Double(steps)
        var below = [SIMD3<Double>](repeating: .zero, count: steps + 1)
        for index in 0..<steps { below[index + 1] = below[index] + WorldSky.extinction(at: (Double(index) + 0.5) * dz) * dz }
        var light = SIMD3<Double>.zero
        for index in 0..<steps {
            let z = (Double(index) + 0.5) * dz, middle = (below[index] + below[index + 1]) / 2, above = below[steps] - middle
            let scattering = SIMD3(5.802e-6, 13.558e-6, 33.1e-6) * (Foundation.exp(-z / 8000) * rayleighPhase) + SIMD3(repeating: 3.996e-6 * Foundation.exp(-z / 1200) * miePhase)
            let dimming = -middle / view.z - above / sun.z
            light += scattering * SIMD3(Foundation.exp(dimming.x), Foundation.exp(dimming.y), Foundation.exp(dimming.z)) * (dz / view.z)
        }
        return light
    }

    @Test func highInTheSkyTheLightIsWhatAFlatAirWouldGive() {
        // The Sun 45° up. Straight up, where the molecules give most of the light, and 5° from the Sun, where the aerosol's forward
        // scattering does: the round Earth differs from the flat one by far less than the 2 % allowed this high.
        let sun = direction(elevation: 45)
        for view in [SIMD3(0.0, 0, 1), direction(elevation: 50)] {
            let round = WorldSky.radiance(view: view, sun: sun, height: 0), level = flat(view: view, sun: sun)
            #expect(simd_reduce_max(abs(round / level - 1)) < 0.02, "\(view): \(round) \(level)")
        }
    }

    @Test func theSettingSunReddensTheHorizonUnderIt() {
        // The Sun just above the horizon: looking toward it low, the sky is red; overhead it is still blue.
        let sun = direction(elevation: 0.5)
        let under = WorldSky.radiance(view: direction(elevation: 2), sun: sun, height: 0)
        let overhead = WorldSky.radiance(view: SIMD3(0, 0, 1), sun: sun, height: 0)
        #expect(under.x > under.z, "\(under)")
        #expect(overhead.z > overhead.x, "\(overhead)")
    }

    @Test func nightFallsWhenTheSunIsDeepBelow() {
        // 18° under, the Earth's shadow covers all the air overhead; 4° under, the air above 15 km still catches the Sun, dimly.
        let day = simd_reduce_max(WorldSky.radiance(view: SIMD3(0, 0, 1), sun: SIMD3(0, 0, 1), height: 0))
        let night = WorldSky.radiance(view: SIMD3(0, 0, 1), sun: direction(elevation: -18), height: 0)
        let twilight = simd_reduce_max(WorldSky.radiance(view: SIMD3(0, 0, 1), sun: direction(elevation: -4), height: 0))
        #expect(night == .zero, "\(night)")
        #expect(twilight > 1e-4 * day && twilight < 0.2 * day, "\(twilight) of \(day)")
    }

    @Test func fromOrbitTheLimbGlowsAndSpaceIsBlack() {
        // From 400 km with the Sun overhead: a ray grazing the air 20 km up is lit and blue; one passing 120 km up misses the air.
        let height = 400_000.0
        func grazing(_ tangent: Double) -> SIMD3<Double> {
            direction(elevation: -acos((WorldSky.groundRadius + tangent) / (WorldSky.groundRadius + height)) / degree)
        }
        let limb = WorldSky.radiance(view: grazing(20_000), sun: SIMD3(0, 0, 1), height: height)
        #expect(limb.z > limb.x && limb.x > 0, "\(limb)")
        #expect(WorldSky.radiance(view: grazing(120_000), sun: SIMD3(0, 0, 1), height: height) == .zero)
    }
}

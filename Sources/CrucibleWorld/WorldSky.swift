import Foundation
import simd

/// The sky's light by single scattering of sunlight (Nishita and others, 1993): molecules scatter by Rayleigh, aerosol by Mie, ozone
/// only absorbs; the Earth a sphere, the air thinning exponentially, ozone in a layer round 25 km. The coefficients are those of
/// Hillaire 2020 for the red, green and blue the window draws (по памяти, не проверено:
/// `docs/research/2026-11-17-terrain-sky.md`). Light is per unit of the Sun's irradiance; directions are unit vectors with z up at
/// the eye.
public enum WorldSky {
    /// m: the ground's and the air's top radii.
    public static let groundRadius = 6_360_000.0, topRadius = 6_460_000.0
    /// 1/m at sea level and m of scale height: Rayleigh scattering, Mie scattering and extinction, ozone absorption.
    public static let rayleigh = SIMD3(5.802e-6, 13.558e-6, 33.1e-6), rayleighHeight = 8000.0
    public static let mieScattering = 3.996e-6, mieExtinction = 4.40e-6, mieHeight = 1200.0, mieAsymmetry = 0.8
    public static let ozone = SIMD3(0.650e-6, 1.881e-6, 0.085e-6), ozoneCentre = 25_000.0, ozoneHalfWidth = 15_000.0

    /// 1/m: how much light the air at `height` m takes out of a beam, colour by colour.
    static func extinction(at height: Double) -> SIMD3<Double> {
        let (molecules, aerosol) = (exp(-height / rayleighHeight), exp(-height / mieHeight))
        let layer = max(0, 1 - abs(height - ozoneCentre) / ozoneHalfWidth)
        return rayleigh * molecules + SIMD3(repeating: mieExtinction * aerosol) + ozone * layer
    }

    /// Where to look along a path `length` m long and how much of it each look stands for: `count` slices, thin near the start, where
    /// the air is densest for a path rising from low down, and growing with the square of the way along.
    static func slices(_ length: Double, _ count: Int) -> [(along: Double, width: Double)] {
        (0..<count).map { index in
            let share = (Double(index) + 0.5) / Double(count)
            return (length * share * share, 2 * length * share / Double(count))
        }
    }

    /// Where a ray from `origin` along `direction` enters and leaves the sphere of `radius` round the Earth's centre; nil if it misses.
    static func sphere(_ origin: SIMD3<Double>, _ direction: SIMD3<Double>, radius: Double) -> (enter: Double, leave: Double)? {
        let b = dot(origin, direction), c = dot(origin, origin) - radius * radius, d = b * b - c
        guard d >= 0 else { return nil }
        return (-b - d.squareRoot(), -b + d.squareRoot())
    }

    /// The share of sunlight, colour by colour, that reaches a point `height` m up from the Sun along `direction`: none behind the
    /// Earth. `steps` slices of the path to the air's top.
    public static func transmittance(height: Double, toward direction: SIMD3<Double>, steps: Int = 64) -> SIMD3<Double> {
        let origin = SIMD3(0, 0, groundRadius + height)
        if let ground = sphere(origin, direction, radius: groundRadius), ground.enter >= 0, ground.leave > 0 { return .zero }
        guard let top = sphere(origin, direction, radius: topRadius), top.leave > 0 else { return SIMD3(repeating: 1) }
        var depth = SIMD3<Double>.zero
        for slice in slices(top.leave, steps) {
            depth += extinction(at: length(origin + direction * slice.along) - groundRadius) * slice.width
        }
        return exp(-depth)
    }

    /// The light along `view` reaching an eye `height` m up when the Sun is along `sun`: what the air between the eye and the
    /// ground, or the air's top, scatters toward it, dimmed on the way in and out. From space the ray starts where it enters the air.
    public static func radiance(view: SIMD3<Double>, sun: SIMD3<Double>, height: Double, steps: Int = 32, sunSteps: Int = 16) -> SIMD3<Double> {
        let eye = SIMD3(0, 0, groundRadius + height)
        guard let top = sphere(eye, view, radius: topRadius), top.leave > 0 else { return .zero }
        let start = max(top.enter, 0)
        var end = top.leave
        if let ground = sphere(eye, view, radius: groundRadius), ground.enter >= 0, ground.leave > 0 { end = ground.enter }
        let cosine = dot(view, sun)
        let rayleighPhase = 3 / (16 * Double.pi) * (1 + cosine * cosine)
        let g = mieAsymmetry
        let miePhase = 3 / (8 * Double.pi) * (1 - g * g) * (1 + cosine * cosine) / ((2 + g * g) * pow(1 + g * g - 2 * g * cosine, 1.5))
        var (depth, light) = (SIMD3<Double>.zero, SIMD3<Double>.zero)
        for slice in slices(end - start, steps) {
            let point = eye + view * (start + slice.along), altitude = length(point) - groundRadius
            let half = extinction(at: altitude) * (slice.width / 2)
            depth += half
            // The Sun's light at the point, along the Sun's direction there: its own height and the Sun's angle to its own up.
            let up = normalize(point), across = sun - dot(sun, up) * up
            let local = SIMD3(length(across), 0, dot(sun, up))
            let sunlight = transmittance(height: altitude, toward: local, steps: sunSteps)
            let scattering = rayleigh * exp(-altitude / rayleighHeight) * rayleighPhase + SIMD3(repeating: mieScattering * exp(-altitude / mieHeight) * miePhase)
            light += exp(-depth) * sunlight * scattering * slice.width
            depth += half
        }
        return light
    }
}

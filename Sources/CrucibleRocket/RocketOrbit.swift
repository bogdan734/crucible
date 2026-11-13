import Foundation
import simd
import CrucibleWorld

/// A two-body orbit round the Earth by Kepler's elements: the semi-major axis, m; the eccentricity; the inclination, the ascending
/// node's longitude, the argument of periapsis and the true anomaly, rad; about the axes the flight is flown in, the poles along z. An
/// orbit with no node takes its node at x, a circle its periapsis at the node (Vallado, Fundamentals of Astrodynamics, §2.5).
public struct RocketOrbit: Equatable, Sendable {
    public var semiMajorAxis: Double
    public var eccentricity: Double
    public var inclination: Double
    public var ascendingNode: Double
    public var periapsisArgument: Double
    public var trueAnomaly: Double
    /// m³/s².
    public var parameter: Double

    /// The orbit of a body at `position`, m, moving at `velocity`, m/s, round the Earth's centre.
    public init(position: SIMD3<Double>, velocity: SIMD3<Double>, parameter: Double = WorldGravity.parameter) {
        let radius = simd_length(position), speed = simd_length(velocity)
        let momentum = simd_cross(position, velocity), node = simd_cross(SIMD3(0, 0, 1), momentum)
        let pointing = ((speed * speed - parameter / radius) * position - simd_dot(position, velocity) * velocity) / parameter
        let eccentricity = simd_length(pointing)
        semiMajorAxis = -parameter / (2 * (speed * speed / 2 - parameter / radius))
        self.eccentricity = eccentricity
        self.parameter = parameter
        inclination = acos(min(1, max(-1, momentum.z / simd_length(momentum))))
        /// The angle from `a` to `b`, past π when `ahead` is false.
        func angle(_ a: SIMD3<Double>, _ b: SIMD3<Double>, ahead: Bool) -> Double {
            let found = acos(min(1, max(-1, simd_dot(a, b) / (simd_length(a) * simd_length(b)))))
            return ahead ? found : 2 * .pi - found
        }
        let flat = simd_length(node) < 1e-12 * simd_length(momentum), round = eccentricity < 1e-11
        let reference = flat ? SIMD3<Double>(1, 0, 0) : node
        ascendingNode = flat ? 0 : (node.y >= 0 ? acos(min(1, max(-1, node.x / simd_length(node)))) : 2 * .pi - acos(min(1, max(-1, node.x / simd_length(node)))))
        // Angles in the orbit's plane run with the motion: ahead of the reference when the cross product points along the momentum.
        func forward(_ from: SIMD3<Double>, _ to: SIMD3<Double>) -> Double { angle(from, to, ahead: simd_dot(simd_cross(from, to), momentum) >= 0) }
        periapsisArgument = round ? 0 : forward(reference, pointing)
        trueAnomaly = round ? forward(reference, position) : forward(pointing, position)
    }

    /// The position and velocity the elements give.
    public func state() -> (position: SIMD3<Double>, velocity: SIMD3<Double>) {
        let semiLatus = semiMajorAxis * (1 - eccentricity * eccentricity), (c, s) = (cos(trueAnomaly), sin(trueAnomaly))
        let radius = semiLatus / (1 + eccentricity * c), speed = (parameter / semiLatus).squareRoot()
        let (inPlane, moving) = (SIMD3(radius * c, radius * s, 0), SIMD3(-speed * s, speed * (eccentricity + c), 0))
        let turn = simd_quatd(angle: ascendingNode, axis: SIMD3(0, 0, 1)) * simd_quatd(angle: inclination, axis: SIMD3(1, 0, 0))
            * simd_quatd(angle: periapsisArgument, axis: SIMD3(0, 0, 1))
        return (turn.act(inPlane), turn.act(moving))
    }

    public var isBound: Bool { eccentricity < 1 }

    /// Where a body coasting from `position`, m, at `velocity`, m/s, is after `duration` s under the Earth's gravitation with J2, in
    /// axes through the Earth's centre that do not turn, z along the pole: no air, and no spin's pull since the axes stand still. Fourth-
    /// order Runge–Kutta steps of at most `step` s.
    public static func coast(position: SIMD3<Double>, velocity: SIMD3<Double>, duration: Double, step: Double) -> (position: SIMD3<Double>, velocity: SIMD3<Double>) {
        var (point, speed, left) = (position, velocity, duration)
        let pull = WorldEllipsoid.gravitation
        while left > 1e-12 {
            let h = min(step, left)
            let (k1v, k1p) = (pull(point), speed)
            let (k2v, k2p) = (pull(point + k1p * (h / 2)), speed + k1v * (h / 2))
            let (k3v, k3p) = (pull(point + k2p * (h / 2)), speed + k2v * (h / 2))
            let (k4v, k4p) = (pull(point + k3p * h), speed + k3v * h)
            let (pathMiddle, pushMiddle) = (k2p + k3p, k2v + k3v)
            point += (k1p + 2 * pathMiddle + k4p) * (h / 6)
            speed += (k1v + 2 * pushMiddle + k4v) * (h / 6)
            left -= h
        }
        return (point, speed)
    }

    /// s round, or infinite for an orbit that does not close.
    public var period: Double { isBound ? 2 * .pi * (semiMajorAxis * semiMajorAxis * semiMajorAxis / parameter).squareRoot() : .infinity }

    /// m above the Earth's mean radius at the nearest and farthest points; the farthest is infinite for an orbit that does not close.
    public var perigeeAltitude: Double { semiMajorAxis * (1 - eccentricity) - WorldGravity.radius }
    public var apogeeAltitude: Double { isBound ? semiMajorAxis * (1 + eccentricity) - WorldGravity.radius : .infinity }
}

/// Coming back through the air.
public enum RocketEntry {
    /// W/m² of convective heating at the stagnation point of a nose of `noseRadius` m at `speed` m/s through air of `density` kg/m³:
    /// Sutton and Graves (NASA TR R-376, 1971), k √(ρ/r_n) v³ with k = 1.7415e-4 for air, as remembered: не проверено.
    public static func suttonGraves(density: Double, noseRadius: Double, speed: Double) -> Double {
        1.7415e-4 * (density / noseRadius).squareRoot() * speed * speed * speed
    }
}

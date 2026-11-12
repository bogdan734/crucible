import Foundation

/// The Earth by WGS 84 (NIMA TR8350.2, 3rd ed.): its ellipsoid, its spin, its normal gravity by Somigliana's formula with the
/// second-order height correction, and its gravitation as a point mass with the J2 flattening term, in the Earth's own axes (x through
/// the equator at Greenwich, z through the north pole).
public enum WorldEllipsoid {
    public static let semiMajorAxis = 6_378_137.0
    public static let flattening = 1 / 298.257223563
    public static let semiMinorAxis = semiMajorAxis * (1 - flattening)
    /// The first eccentricity squared.
    public static let eccentricitySquared = flattening * (2 - flattening)
    /// m³/s².
    public static let gravitationalParameter = 3.986004418e14
    /// rad/s.
    public static let rotation = 7.292115e-5
    /// The second zonal harmonic, unnormalised: −√5 C̄₂₀ of EGM96 (C̄₂₀ = −0.484166774985e-3).
    public static let j2 = 1.08262982131e-3
    /// m/s² on the equator and at the poles.
    static let equatorGravity = 9.7803253359
    static let poleGravity = 9.8321849378

    /// m/s² of normal gravity at geodetic `latitude` (rad) and `height` m above the ellipsoid.
    public static func normalGravity(latitude: Double, height: Double) -> Double {
        let sine = sin(latitude), squared = sine * sine
        let somigliana = semiMinorAxis * poleGravity / (semiMajorAxis * equatorGravity) - 1
        let surface = equatorGravity * (1 + somigliana * squared) / (1 - eccentricitySquared * squared).squareRoot()
        let spin = rotation * rotation * semiMajorAxis * semiMajorAxis * semiMinorAxis / gravitationalParameter
        return surface * (1 - 2 / semiMajorAxis * (1 + flattening + spin - 2 * flattening * squared) * height + 3 / (semiMajorAxis * semiMajorAxis) * height * height)
    }

    /// m in the Earth's axes of geodetic `latitude`, `longitude` (rad) and `height` m.
    public static func position(latitude: Double, longitude: Double, height: Double) -> SIMD3<Double> {
        let sine = sin(latitude), normal = semiMajorAxis / (1 - eccentricitySquared * sine * sine).squareRoot()
        return SIMD3(
            (normal + height) * cos(latitude) * cos(longitude), (normal + height) * cos(latitude) * sin(longitude), (normal * (1 - eccentricitySquared) + height) * sine)
    }

    /// The geodetic latitude, longitude (rad) and height (m) of `point` in the Earth's axes, by fixed-point steps on the latitude.
    public static func geodetic(_ point: SIMD3<Double>) -> (latitude: Double, longitude: Double, height: Double) {
        let across = (point.x * point.x + point.y * point.y).squareRoot(), longitude = atan2(point.y, point.x)
        var latitude = atan2(point.z, across * (1 - eccentricitySquared)), height = 0.0
        for _ in 0..<20 {
            let sine = sin(latitude), normal = semiMajorAxis / (1 - eccentricitySquared * sine * sine).squareRoot()
            // Near the poles the height is read off z, elsewhere off the distance from the axis.
            height = abs(cos(latitude)) > 1e-3 ? across / cos(latitude) - normal : point.z / sine - normal * (1 - eccentricitySquared)
            let next = atan2(point.z, across * (1 - eccentricitySquared * normal / (normal + height)))
            if abs(next - latitude) < 1e-15 { break }
            latitude = next
        }
        return (latitude, longitude, height)
    }

    /// m/s² of gravitation at `point` in the Earth's axes: the point mass and J2, without the spin's centrifugal pull.
    public static func gravitation(_ point: SIMD3<Double>) -> SIMD3<Double> {
        let squared = (point * point).sum(), radius = squared.squareRoot()
        let zonal = 1.5 * j2 * semiMajorAxis * semiMajorAxis / squared, polar = point.z * point.z / squared
        let pull = -gravitationalParameter / (squared * radius)
        return SIMD3(pull * point.x * (1 + zonal * (1 - 5 * polar)), pull * point.y * (1 + zonal * (1 - 5 * polar)), pull * point.z * (1 + zonal * (3 - 5 * polar)))
    }
}

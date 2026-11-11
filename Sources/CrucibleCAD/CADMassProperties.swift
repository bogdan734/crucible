import Foundation
import simd

/// Where the mass of a solid is and how it resists turning, for a density of 1: the numbers of a real body are these times the
/// density of its material in kg/m³. Metres and m⁵ (kg·m² for each kg/m³).
public struct CADMassProperties: Equatable, Sendable {
    public var centerOfMass: SIMD3<Double>
    /// The inertia tensor about the centre of mass, in the axes of the world: the moments about x, y and z...
    public var diagonal: SIMD3<Double>
    /// ...and the products of inertia xy, xz and yz, each minus the integral of the two coordinates, as in a textbook tensor.
    public var products: SIMD3<Double>

    public init(centerOfMass: SIMD3<Double>, diagonal: SIMD3<Double>, products: SIMD3<Double> = .zero) {
        self.centerOfMass = centerOfMass
        self.diagonal = diagonal
        self.products = products
    }

    /// What a result that has not been measured holds.
    public static let none = CADMassProperties(centerOfMass: .zero, diagonal: .zero)

    /// The moments about the three principal axes, smallest first.
    public var principalMoments: SIMD3<Double> {
        var a = [[diagonal.x, products.x, products.y], [products.x, diagonal.y, products.z], [products.y, products.z, diagonal.z]]
        // Jacobi: turn away the largest product of inertia until none is left; three by three needs a handful of turns.
        for _ in 0..<60 {
            var (p, q) = (0, 1)
            if abs(a[0][2]) > abs(a[p][q]) { (p, q) = (0, 2) }
            if abs(a[1][2]) > abs(a[p][q]) { (p, q) = (1, 2) }
            let scale = abs(a[0][0]) + abs(a[1][1]) + abs(a[2][2])
            if abs(a[p][q]) <= 1e-16 * scale { break }
            let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
            let t = (theta < 0 ? -1.0 : 1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
            let c = 1 / (t * t + 1).squareRoot(), s = t * c
            let (app, aqq, apq) = (a[p][p], a[q][q], a[p][q])
            a[p][p] = app - t * apq
            a[q][q] = aqq + t * apq
            a[p][q] = 0
            a[q][p] = 0
            for r in 0..<3 where r != p && r != q {
                let (arp, arq) = (a[r][p], a[r][q])
                a[r][p] = c * arp - s * arq
                a[p][r] = a[r][p]
                a[r][q] = s * arp + c * arq
                a[q][r] = a[r][q]
            }
        }
        let moments = [a[0][0], a[1][1], a[2][2]].sorted()
        return SIMD3(moments[0], moments[1], moments[2])
    }
}

/// Exponents of the seven SI base dimensions: metre, kilogram, second, ampere, kelvin, mole, candela.
///
/// Angle is dimensionless, so angular velocity and frequency are the same dimension.
/// Only angular-velocity units (rpm, rad/s) are registered until a slice needs hertz.
public struct Dimension: Hashable, Codable, Sendable {
    public var m: Int8
    public var kg: Int8
    public var s: Int8
    public var a: Int8
    public var k: Int8
    public var mol: Int8
    public var cd: Int8

    public init(m: Int8 = 0, kg: Int8 = 0, s: Int8 = 0, a: Int8 = 0, k: Int8 = 0, mol: Int8 = 0, cd: Int8 = 0) {
        self.m = m
        self.kg = kg
        self.s = s
        self.a = a
        self.k = k
        self.mol = mol
        self.cd = cd
    }

    public static func * (l: Dimension, r: Dimension) -> Dimension {
        Dimension(
            m: l.m + r.m, kg: l.kg + r.kg, s: l.s + r.s, a: l.a + r.a,
            k: l.k + r.k, mol: l.mol + r.mol, cd: l.cd + r.cd)
    }

    public static func / (l: Dimension, r: Dimension) -> Dimension {
        Dimension(
            m: l.m - r.m, kg: l.kg - r.kg, s: l.s - r.s, a: l.a - r.a,
            k: l.k - r.k, mol: l.mol - r.mol, cd: l.cd - r.cd)
    }

    public static let dimensionless = Dimension()
    public static let length = Dimension(m: 1)
    public static let mass = Dimension(kg: 1)
    public static let time = Dimension(s: 1)
    public static let temperature = Dimension(k: 1)
    public static let area = length * length
    public static let volume = area * length
    public static let velocity = length / time
    public static let acceleration = velocity / time
    public static let force = mass * acceleration
    public static let pressure = force / area
    public static let energy = force * length
    public static let torque = energy
    public static let power = energy / time
    public static let angularVelocity = dimensionless / time
    public static let density = mass / volume
    public static let massFlow = mass / time
    public static let volumeFlow = volume / time
    public static let thermalConductance = power / temperature
    public static let specificEnergy = energy / mass
    public static let specificHeat = specificEnergy / temperature
    public static let molarEnergy = energy / Dimension(mol: 1)
    public static let viscosity = pressure * time
    public static let conductivity = power / (length * temperature)
    public static let thermalResistance = temperature / power
    public static let expansion = dimensionless / temperature
}

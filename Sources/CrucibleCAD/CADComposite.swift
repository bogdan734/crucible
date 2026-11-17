import Foundation

/// What a composite is made of, a fibre or particles or a matrix, as far as its mixing rules need it. SI throughout. A fibre that is
/// not isotropic (carbon, aramid) has its own numbers across itself.
public struct CADConstituent: Equatable, Sendable {
    public var name: String
    /// Young's modulus, Pa: along the fibre.
    public var youngs: Double
    /// Across the fibre; nil when it is the same.
    public var transverseYoungs: Double?
    public var poisson: Double
    /// Shear modulus along the fibre, Pa; nil for an isotropic material, whose modulus and Poisson's ratio give it.
    public var shear: Double?
    public var density: Double
    /// Linear expansion, 1/K, along and across.
    public var expansion: Double?
    public var transverseExpansion: Double?
    /// Conductivity, W/(m·K), along and across.
    public var conductivity: Double?
    public var transverseConductivity: Double?
    /// J/(kg·K).
    public var specificHeat: Double?
    public var source: String

    public init(
        name: String, youngs: Double, transverseYoungs: Double? = nil, poisson: Double, shear: Double? = nil, density: Double, expansion: Double? = nil,
        transverseExpansion: Double? = nil, conductivity: Double? = nil, transverseConductivity: Double? = nil, specificHeat: Double? = nil, source: String
    ) {
        self.name = name
        self.youngs = youngs
        self.transverseYoungs = transverseYoungs
        self.poisson = poisson
        self.shear = shear
        self.density = density
        self.expansion = expansion
        self.transverseExpansion = transverseExpansion
        self.conductivity = conductivity
        self.transverseConductivity = transverseConductivity
        self.specificHeat = specificHeat
        self.source = source
    }

    /// A material of the table as a matrix or as particles.
    public init(_ material: CADMaterial) {
        self.init(
            name: material.name, youngs: material.youngs, poisson: material.poisson, density: material.density, expansion: material.expansion,
            conductivity: material.conductivity, specificHeat: material.specificHeat, source: "the table's \(material.name)")
    }

    var axialShear: Double { shear ?? youngs / (2 * (1 + poisson)) }
}

/// A composite of two constituents: its density exactly, its moduli between bounds
/// (`docs/research/2026-11-13-chem-own-substance-material-note.md` §8).
public struct CADComposite: Equatable, Sendable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// How it is laid up, which says which of its stand-ins is the one: `lamina`, `quasiIsotropic` or `particulate`.
    public enum Layup: String, CaseIterable, Sendable {
        /// Every fibre one way: not isotropic, for hand checks only.
        case unidirectional
        /// Equal layers at 0°, ±45° and 90°, or a mat of random long fibres: isotropic in its plane.
        case quasiIsotropic
        /// Particles in a matrix: isotropic.
        case particles
    }

    public var fibre: CADConstituent
    public var matrix: CADConstituent
    /// The fibre's, or the particles', share of the volume, and the voids'.
    public var share: Double
    public var voids: Double

    public init(fibre: CADConstituent, matrix: CADConstituent, share: Double, voids: Double = 0) throws(Problem) {
        guard share >= 0, voids >= 0, share + voids <= 1 else { throw Problem("the shares of the fibre and of the voids must be 0 or more and together 1 at most") }
        for part in [fibre, matrix] {
            guard part.youngs > 0, part.density > 0, part.poisson > -1, part.poisson < 0.5 else {
                throw Problem("\(part.name) needs a positive modulus and density and a Poisson's ratio between -1 and 0.5")
            }
        }
        (self.fibre, self.matrix, self.share, self.voids) = (fibre, matrix, share, voids)
    }

    /// The fibre's share by volume from its share by mass: the voids take their share of the volume and weigh nothing.
    public static func volumeShare(massShare: Double, fibreDensity: Double, matrixDensity: Double, voids: Double = 0) -> Double {
        let fibre = massShare / fibreDensity, matrix = (1 - massShare) / matrixDensity
        return fibre / (fibre + matrix) * (1 - voids)
    }

    /// Halpin and Tsai's estimate of a property across the fibres: ξ → 0 is the lower bound (equal stress), ξ → ∞ the upper (equal strain).
    static func halpinTsai(fibre: Double, matrix: Double, share: Double, xi: Double) -> Double {
        let eta = (fibre / matrix - 1) / (fibre / matrix + xi)
        return matrix * (1 + xi * eta * share) / (1 - eta * share)
    }

    /// kg/m³, exact.
    public var density: Double { share * fibre.density + (1 - share - voids) * matrix.density }

    /// The fibre's share by mass.
    public var fibreMassShare: Double { share * fibre.density / density }

    /// J/(kg·K), exact by mass; nil unless both have it.
    public var specificHeat: Double? {
        guard let ours = fibre.specificHeat, let theirs = matrix.specificHeat else { return nil }
        return (share * fibre.density * ours + (1 - share - voids) * matrix.density * theirs) / density
    }

    /// One layer with every fibre one way: along the fibres the rule of mixtures (voids carry nothing), across them and in shear Halpin
    /// and Tsai's estimate with the lower bound beside it; voids are not modelled across the fibres.
    public struct Lamina: Equatable, Sendable {
        public var youngsAlong: Double
        public var youngsAcross: Double
        public var youngsAcrossLower: Double
        public var poisson: Double
        public var shear: Double
        public var shearLower: Double
        public var expansionAlong: Double?
        public var expansionAcross: Double?
        public var conductivityAlong: Double?
        public var conductivityAcross: Double?
    }

    public var lamina: Lamina {
        let matrixShare = 1 - share - voids, across = fibre.transverseYoungs ?? fibre.youngs
        let matrixShear = matrix.youngs / (2 * (1 + matrix.poisson))
        var layer = Lamina(
            youngsAlong: share * fibre.youngs + matrixShare * matrix.youngs,
            youngsAcross: Self.halpinTsai(fibre: across, matrix: matrix.youngs, share: share, xi: 2),
            youngsAcrossLower: 1 / (share / across + (1 - share) / matrix.youngs),
            poisson: share * fibre.poisson + (1 - share) * matrix.poisson,
            shear: Self.halpinTsai(fibre: fibre.axialShear, matrix: matrixShear, share: share, xi: 1),
            shearLower: 1 / (share / fibre.axialShear + (1 - share) / matrixShear))
        if let ours = fibre.expansion, let theirs = matrix.expansion {
            // Schapery: along, each constituent's growth weighed by its stiffness; across, their growths less what the lengthwise one pulls in.
            let along = (fibre.youngs * ours * share + matrix.youngs * theirs * matrixShare) / (fibre.youngs * share + matrix.youngs * matrixShare)
            layer.expansionAlong = along
            layer.expansionAcross = (1 + fibre.poisson) * (fibre.transverseExpansion ?? ours) * share + (1 + matrix.poisson) * theirs * matrixShare - along * layer.poisson
        }
        if let ours = fibre.conductivity, let theirs = matrix.conductivity {
            layer.conductivityAlong = share * ours + matrixShare * theirs
            layer.conductivityAcross = Self.halpinTsai(fibre: fibre.transverseConductivity ?? ours, matrix: theirs, share: share, xi: 1)
        }
        return layer
    }

    /// An isotropic stand-in: modulus, Poisson's ratio and, where the constituents have them, expansion and conductivity; `youngsUpper`
    /// is the other bound where the model has one.
    public struct Isotropic: Equatable, Sendable {
        public var youngs: Double
        public var poisson: Double
        public var youngsUpper: Double?
        public var expansion: Double?
        public var conductivity: Double?
    }

    /// The laminate of equal layers at 0°, ±45° and 90° in its plane, from the layer's invariants (Tsai and Pagano).
    public var quasiIsotropic: Isotropic {
        let layer = lamina
        let weakness = 1 - layer.poisson * layer.poisson * layer.youngsAcross / layer.youngsAlong
        let (q11, q22, q66) = (layer.youngsAlong / weakness, layer.youngsAcross / weakness, layer.shear)
        let q12 = layer.poisson * q22
        let u1 = (3 * q11 + 3 * q22 + 2 * q12 + 4 * q66) / 8, u4 = (q11 + q22 + 6 * q12 - 4 * q66) / 8
        var plate = Isotropic(youngs: (u1 * u1 - u4 * u4) / u1, poisson: u4 / u1)
        if let along = layer.expansionAlong, let across = layer.expansionAcross {
            plate.expansion = ((q11 + q12) * along + (q22 + q12) * across) / (q11 + q22 + 2 * q12)
        }
        if let along = layer.conductivityAlong, let across = layer.conductivityAcross { plate.conductivity = (along + across) / 2 }
        return plate
    }

    /// Particles in a matrix by Hashin and Shtrikman's bounds on the bulk and shear moduli: the lower pair, where stiff particles in a
    /// soft matrix sit, with the upper modulus beside it; the conductivity at its lower bound (Maxwell's formula).
    public var particulate: Isotropic {
        func moduli(_ part: CADConstituent) -> (bulk: Double, shear: Double) { (part.youngs / (3 * (1 - 2 * part.poisson)), part.youngs / (2 * (1 + part.poisson))) }
        /// The bound in which `coat` surrounds `core`, whose share is `share`.
        func bound(coat: (bulk: Double, shear: Double), core: (bulk: Double, shear: Double), share: Double) -> (bulk: Double, shear: Double) {
            let (k, g) = coat
            let bulk = core.bulk == k ? k : k + share / (1 / (core.bulk - k) + 3 * (1 - share) / (3 * k + 4 * g))
            let shear = core.shear == g ? g : g + share / (1 / (core.shear - g) + 6 * (1 - share) * (k + 2 * g) / (5 * g * (3 * k + 4 * g)))
            return (bulk, shear)
        }
        func youngs(_ pair: (bulk: Double, shear: Double)) -> Double { 9 * pair.bulk * pair.shear / (3 * pair.bulk + pair.shear) }
        let (grains, around) = (moduli(fibre), moduli(matrix))
        let one = bound(coat: around, core: grains, share: share), two = bound(coat: grains, core: around, share: 1 - share)
        let lower = (bulk: min(one.bulk, two.bulk), shear: min(one.shear, two.shear)), upper = (bulk: max(one.bulk, two.bulk), shear: max(one.shear, two.shear))
        var solid = Isotropic(youngs: youngs(lower), poisson: (3 * lower.bulk - 2 * lower.shear) / (2 * (3 * lower.bulk + lower.shear)), youngsUpper: youngs(upper))
        if let ours = fibre.conductivity, let theirs = matrix.conductivity {
            let (low, high, lowShare) = ours > theirs ? (theirs, ours, 1 - share) : (ours, theirs, share)
            solid.conductivity = high == low ? low : low + (1 - lowShare) / (1 / (high - low) + lowShare / (3 * low))
        }
        if let ours = fibre.expansion, let theirs = matrix.expansion {
            // Levin's relation between the expansion and the bulk modulus of a two-phase solid.
            let bulk = lower.bulk
            solid.expansion = grains.bulk == around.bulk ? share * ours + (1 - share) * theirs
                : theirs + (ours - theirs) * (1 / bulk - 1 / around.bulk) / (1 / grains.bulk - 1 / around.bulk)
        }
        return solid
    }
}

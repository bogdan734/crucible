/// The fibres, particles and matrices a composite card may name: typical figures of the makers' sheets and handbooks, as remembered
/// (не проверено), each with that said; a real part needs its own supplier's. A metal matrix is the table's own material.
public enum CADConstituents {
    private static let remembered = "typical of makers' sheets and handbooks, as remembered: не проверено"

    public static let fibres: [CADConstituent] = [
        CADConstituent(
            name: "E-glass", youngs: 72e9, poisson: 0.22, density: 2540, expansion: 5.0e-6, conductivity: 1.0, specificHeat: 800, source: remembered),
        CADConstituent(
            name: "S-glass", youngs: 86e9, poisson: 0.22, density: 2490, expansion: 2.9e-6, conductivity: 1.4, specificHeat: 735, source: remembered),
        CADConstituent(
            name: "carbon", youngs: 230e9, transverseYoungs: 15e9, poisson: 0.20, shear: 15e9, density: 1760, expansion: -0.5e-6, transverseExpansion: 10e-6,
            conductivity: 10, transverseConductivity: 2, specificHeat: 710, source: "standard modulus (T300 class); " + remembered),
        CADConstituent(
            name: "carbon HM", youngs: 390e9, transverseYoungs: 6e9, poisson: 0.20, shear: 20e9, density: 1810, expansion: -1.0e-6, transverseExpansion: 10e-6,
            conductivity: 70, transverseConductivity: 2, specificHeat: 710, source: "high modulus (M40 class); " + remembered),
        CADConstituent(
            name: "aramid", youngs: 124e9, transverseYoungs: 5.5e9, poisson: 0.36, shear: 2.9e9, density: 1440, expansion: -2.0e-6, transverseExpansion: 60e-6,
            specificHeat: 1420, source: "Kevlar 49 class; " + remembered),
    ]

    public static let particles: [CADConstituent] = [
        CADConstituent(name: "glass beads", youngs: 72e9, poisson: 0.22, density: 2540, expansion: 5.0e-6, conductivity: 1.0, specificHeat: 800, source: remembered),
        CADConstituent(name: "alumina", youngs: 380e9, poisson: 0.22, density: 3950, expansion: 8.1e-6, conductivity: 30, specificHeat: 880, source: remembered),
        CADConstituent(name: "silicon carbide", youngs: 410e9, poisson: 0.14, density: 3210, expansion: 4.0e-6, conductivity: 120, specificHeat: 750, source: remembered),
        CADConstituent(name: "tungsten carbide", youngs: 700e9, poisson: 0.24, density: 15_600, expansion: 5.2e-6, conductivity: 84, specificHeat: 200, source: remembered),
    ]

    public static let matrices: [CADConstituent] = [
        CADConstituent(name: "epoxy", youngs: 3.5e9, poisson: 0.35, density: 1200, expansion: 55e-6, conductivity: 0.2, specificHeat: 1100, source: remembered),
        CADConstituent(name: "polyester", youngs: 3.4e9, poisson: 0.35, density: 1200, expansion: 80e-6, conductivity: 0.2, specificHeat: 1200, source: remembered),
        CADConstituent(name: "vinylester", youngs: 3.4e9, poisson: 0.35, density: 1150, expansion: 65e-6, conductivity: 0.2, specificHeat: 1200, source: remembered),
        CADConstituent(name: "polypropylene", youngs: 1.5e9, poisson: 0.42, density: 905, expansion: 100e-6, conductivity: 0.2, specificHeat: 1900, source: remembered),
        CADConstituent(name: "polyamide 6", youngs: 2.8e9, poisson: 0.39, density: 1140, expansion: 85e-6, conductivity: 0.25, specificHeat: 1700, source: remembered),
        CADConstituent(name: "cobalt", youngs: 209e9, poisson: 0.31, density: 8900, expansion: 13e-6, conductivity: 100, specificHeat: 420, source: remembered),
    ] + CADMaterials.all.filter { ["aluminium", "titanium", "steel"].contains($0.name) }.map(CADConstituent.init)

    /// The constituent called `name` among `list`, whatever its case.
    public static func named(_ name: String, in list: [CADConstituent]) -> CADConstituent? {
        list.first { $0.name.lowercased() == name.lowercased() }
    }
}

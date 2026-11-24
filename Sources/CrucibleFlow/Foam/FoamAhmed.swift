import CrucibleCAD
import Foundation

/// The Ahmed body (Ahmed, Ramm, Faltin 1984; dimensions in `Validation/refs/ahmed1984.json`) built by FreeCAD and blown at 60 m/s
/// over the tunnel's floor with OpenFOAM, its drag without the stilts against the measured one.
enum FoamAhmed {
    /// The body in mm: a box 1044 × 389 × 288 standing 50 above the floor, its four front edges rounded to 100, its rear top cut off
    /// along a slant 222 long at `degrees` to the horizontal.
    static func recipe(degrees: Double) -> CADRecipe {
        let radians = degrees * .pi / 180, start = 1044 - 222 * cos(radians)
        return CADRecipe(features: [
            CADFeature(kind: .box, id: "block", size: [1044, 389, 288], at: [0, -194.5, 50]),
            CADFeature(kind: .fillet, id: "nose", radius: 100, base: "block", edges: "all", within: [[-1, -200, 40], [1, 200, 350]]),
            CADFeature(kind: .box, id: "lid", size: [600, 500, 300], at: [.number(start), -250, 338]),
            CADFeature(kind: .rotate, id: "slant", at: [.number(start), 0, 338], base: "lid", angle: .number(degrees), axis: "y"),
            CADFeature(kind: .cut, id: "body", base: "nose", tool: "slant"),
        ])
    }

    /// The tunnel round the body, x along the flow from its nose: 3 m ahead, 6 m behind, 2.5 m to each side and up, so the body
    /// blocks 0.9 % of it; cubes of 0.1 m halved five times on the surface (3 mm), three times round the body and its wake
    /// (12.5 mm) and four times behind the slant and the base, from 0.75 to 1.75 m (6.25 mm): the drag is the wake's, and at 12.5 mm
    /// it came 3 % higher at 25° and 5 % higher at 35°. Three layers on the body; k-ω SST with the tunnel's low turbulence.
    static func setup(surface: String, processes: Int, iterations: Int) -> FoamExternal.Setup {
        var setup = FoamExternal.Setup(
            surface: surface, speed: 60, viscosity: 1.46e-5, flow: .turbulent(intensity: 0.002, viscosityRatio: 10), floor: .fixed,
            low: [-3, -2.5, 0], high: [7, 2.5, 2.5], air: [-2.5, 0.01, 1.2], cell: 0.1, surfaceLevel: 5,
            near: (low: [-0.2, -0.35, 0], high: [2.5, 0.35, 0.6], level: 3), layers: 3, area: 0.389 * 0.288, length: 1.044,
            iterations: iterations, processes: processes)
        setup.wake = (low: [0.75, -0.3, 0], high: [1.75, 0.3, 0.45], level: 4)
        return setup
    }

    /// The drag coefficient of the body at `degrees` of slant, and the run it came from.
    static func drag(degrees: Double, processes: Int, iterations: Int, in directory: URL) async throws -> FoamExternal.Result {
        let cad = CADEngine(work: directory.appendingPathComponent("cad"))
        defer { Task { await cad.stop() } }
        let built = try await cad.run(recipe(degrees: degrees))
        let surface = try FoamSurface.scaled(Data(contentsOf: built.stl), by: 0.001)
        return try await FoamExternal(setup(surface: surface, processes: processes, iterations: iterations))
            .solve(engine: FoamEngine(), in: directory.appendingPathComponent("foam"), timeout: 4 * 3600)
    }
}

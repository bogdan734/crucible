import CrucibleCore
import CrucibleGeometry
import Foundation

/// The S2 gates: lift of the NACA 0012 against Ladson (1988) and drag of the Ahmed body against Ahmed et al. (1984).
enum ShapeCases {
    /// NACA 0012 with a 128-cell chord, quasi-2D (4 cells of span, periodic), Re 6 million, at 0, 2, 4, 6 and 8°.
    static let naca0012 = ValidationCase(name: "NACA 0012 lift (Ladson 1988)") { context in
        let reference = try context.reference("ladson1988_naca0012.json")
        guard let rows = reference["grit80"] as? [[Double]] else { throw LBMError.gpu("ladson1988_naca0012.json has no grit80 data") }
        let sorted = rows.sorted { $0[0] < $1[0] }
        func ladson(_ alpha: Double) -> Double {
            guard let upper = sorted.firstIndex(where: { $0[0] >= alpha }), upper > 0 else { return .nan }
            let (a, b) = (sorted[upper - 1], sorted[upper])
            return a[1] + (b[1] - a[1]) * (alpha - a[0]) / (b[0] - a[0])
        }
        var results: [ValidationResult] = []
        for degrees in [0.0, 2, 4, 6, 8] {
            let lift = try nacaLift(context, degrees: degrees, chord: 128)
            results.append(ValidationResult(
                "cL at \(Int(degrees))°", value: lift, reference: ladson(degrees),
                rule: degrees == 0 ? .absolute(0.03) : .relative(0.10)))
        }
        return results
    }

    private static func nacaLift(_ context: ValidationContext, degrees: Double, chord c: Int) throws -> Double {
        let grid = GridSize(nx: 8 * c, ny: 4, nz: 6 * c)
        let u = 0.05
        let settings = FlowSettings(
            tau: 0.5 + 3 * u * Double(c) / 6e6, collision: .regularized, smagorinsky: 0.17, inflow: .uniform([u, 0, 0]),
            sponge: max(4, grid.nx / 12), wallModel: true)
        let solver = try context.solver(grid, .fp16s, settings)
        var graph = ModelGraph()
        let wing = Component(
            id: "wing", kind: "naca_wing", name: "NACA 0012",
            values: [
                "chord": .number(1), "span": .number(100), "x": .number(2.5), "z": .number(3),
                "ry": .number(degrees * .pi / 180),
            ])
        graph = try graph.applying(.add(wing), registry: ShapeKinds.registry).graph
        let program = try ShapeCompiler.compile(graph, bodies: ["wing"], registry: ShapeKinds.registry)
        try Voxelizer(context: context.gpu, program: program)
            .voxelize(solver, layout: TunnelLayout(origin: .zero, dx: 1 / Double(c), road: .none))
        solver.initialize()
        let steps = Int(20 * Double(c) / u)
        solver.step(steps * 4 / 5)
        var lift = 0.0
        var samples = 0
        while solver.timeStep < steps {
            solver.step(min(steps / 100, steps - solver.timeStep))
            // Two neighbouring steps: the non-equilibrium part flips sign from one to the next.
            let first = solver.forces()[1]?.force.z ?? .nan
            solver.step(1)
            lift += (first + (solver.forces()[1]?.force.z ?? .nan)) / 2
            samples += 1
        }
        return lift / Double(samples) / (0.5 * u * u * Double(c) * Double(grid.ny))
    }

    /// The Ahmed body at 60 m/s (Re 4.29 million by length) over a fixed floor, drag of the body without stilts.
    static func ahmed(degrees: Int, fidelity: Fidelity, tolerance: Double) -> ValidationCase {
        ValidationCase(name: "Ahmed body \(degrees)° (\(fidelity))") { context in
            let reference = try context.reference("ahmed1984.json")
            guard let drag = reference["drag"] as? [String: Any], let slant = drag["slant\(degrees)"] as? [String: Any],
                let cd = slant["cd"] as? Double
            else { throw LBMError.gpu("ahmed1984.json has no cd for \(degrees)°") }
            guard let preset = ShapePresets.all.first(where: { $0.id == "ahmed\(degrees)" }) else {
                throw LBMError.gpu("no Ahmed preset for \(degrees)°")
            }
            var graph = ModelGraph()
            let tunnel = Component(
                id: "tunnel", kind: "wind_tunnel", name: "Труба", values: ["speed": .number(60), "road": .choice("fixed")])
            graph = try graph.applying(.add(tunnel), registry: FlowKinds.registry).graph
            graph = try graph.applying(preset.make("tunnel", graph).command, registry: FlowKinds.registry).graph
            let result = try await TunnelSimulation(context: context.gpu).run(graph, target: "tunnel", fidelity: fidelity) { _ in }
            guard let measured = result.metrics["cd"] else { throw LBMError.gpu("the tunnel gave no cd") }
            return [ValidationResult("cD", value: measured.value, reference: cd, rule: .relative(tolerance))]
        }
    }
}

import CrucibleCAD
import CrucibleCore
import CrucibleStudy
import Foundation

/// The fast models (S13) against our own solvers: a family of runs, each run guessed by a model fitted to the other four fifths
/// (`SurrogateCheck`).
enum StudyCases {
    /// A steel cantilever 10 mm wide, held at one end and pushed down at the other: 60 CalculiX runs over its length 200–300 mm, its
    /// depth 8–12 mm and the force 200–400 N, spread by Halton's points. The tip's sag, smooth where the stress at the clamped root is
    /// not (it grows as the mesh is refined), guessed within 5 % on average and within two spreads at 90 % of the runs.
    static let cantilever = ValidationCase(name: "fast model of a CalculiX cantilever") { _ in
        guard let steel = CADMaterials.named("steel") else { throw CADError.failed("the material table has no steel") }
        let engine = CADEngine()
        var x: [[Double]] = [], y: [Double] = []
        for index in 1...60 {
            let (length, depth, force) = (200 + 100 * halton(index, 2), 8 + 4 * halton(index, 3), 200 + 200 * halton(index, 5))
            let study = CADStudy(material: steel, supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -force])])
            let stress = try await engine.stress(CADRecipe(features: [.box("beam", size: [.number(length), 10, .number(depth)])]), study: study)
            x.append([length / 1000, depth / 1000, force])
            y.append(stress.maxDisplacement)
        }
        await engine.stop()
        let inputs = ["length", "depth", "force"].map { ParameterPath(component: "beam", key: ParamKey($0)) }
        let check = try SurrogateCheck.of(RunDataset(inputs: inputs, x: x, y: y), folds: 5)
        return [
            ValidationResult("mean error on unseen runs", value: check.meanError, reference: 0, rule: .absolute(0.05)),
            ValidationResult("unseen runs within two spreads", value: check.covered, reference: 0.9, rule: .atLeast),
        ]
    }

    /// The lightest steel cantilever, 10 mm wide with 300 N at its tip, 200–300 mm long and 8–30 mm deep, that sags at most half what a
    /// stiffness limit of 2 mm allows (a safety factor of 2 on the sag: the stress at the clamped root grows with the mesh and is no
    /// number to design to), found by `Screening` in a third of the CalculiX runs of a Latin hypercube of 60, and as light as its best
    /// within 2 %.
    static let screening = ValidationCase(name: "screening of a CalculiX cantilever") { _ in
        guard let steel = CADMaterials.named("steel") else { throw CADError.failed("the material table has no steel") }
        let engine = CADEngine()
        let study = CADStudy(material: steel, supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -300])])
        // The inputs are the length and the depth in mm; a run's result is the safety factor of the sag, 2 mm over the tip's.
        func safety(_ x: [Double]) async throws -> Double {
            let stress = try await engine.stress(CADRecipe(features: [.box("beam", size: [.number(x[0]), 10, .number(x[1])])]), study: study)
            return 0.002 / stress.maxDisplacement
        }
        func cost(_ x: [Double], _ safety: Double) -> Double { 7850 * (x[0] / 1000) * 0.010 * (x[1] / 1000) + 100 * max(0, 2 - safety) }
        let bounds = [200.0...300.0, 8.0...30.0]
        var sweep = Double.infinity
        for point in LatinHypercube.points(count: 60, bounds: bounds, seed: 1) { sweep = min(sweep, cost(point, try await safety(point))) }
        let found = try await Screening(bounds: bounds, seed: 1).minimize(initial: 6, rounds: 4, picks: 3, cost: cost, measure: safety)
        await engine.stop()
        return [
            ValidationResult("lightest found within 2 % of the sweep's (ratio)", value: 1.02 * sweep / found.cost, reference: 1, rule: .atLeast),
            ValidationResult("runs short of a third of the sweep's", value: 20 - Double(found.runs), reference: 0, rule: .atLeast),
            ValidationResult("safety of the lightest", value: found.result, reference: 2, rule: .atLeast),
        ]
    }

    /// A ball in the lattice tunnel without a floor, 40 draft runs over its radius 0.1–0.3 m and the wind 10–30 m/s, each kept as the app
    /// keeps a run (the model and its numbers) and read back as a family by `RunDataset`: Cd guessed within 5 % on average and within two
    /// spreads at 90 % of the runs.
    static let tunnelBalls = ValidationCase(name: "fast model of the lattice tunnel") { context in
        let simulation = TunnelSimulation(context: context.gpu)
        var records: [RunRecord] = []
        for index in 1...40 {
            let (radius, speed) = (0.1 + 0.2 * halton(index, 2), 10 + 20 * halton(index, 3))
            var graph = ModelGraph()
            for component in [
                Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel", values: ["speed": .number(speed), "road": .choice("none")]),
                Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel", values: ["radius": .number(radius)]),
            ] { graph = try graph.applying(.add(component), registry: FlowKinds.registry).graph }
            let result = try await simulation.run(graph, target: "tunnel", fidelity: .look) { _ in }
            records.append(RunRecord(label: "ball \(index)", target: "tunnel", result: result, model: graph))
        }
        let data = try RunDataset.make(records, target: "tunnel", fidelity: .look, metric: "cd", registry: FlowKinds.registry)
        let check = try SurrogateCheck.of(data, folds: 5)
        return [
            ValidationResult("mean error on unseen runs", value: check.meanError, reference: 0, rule: .absolute(0.05)),
            ValidationResult("unseen runs within two spreads", value: check.covered, reference: 0.9, rule: .atLeast),
        ]
    }

    /// The `index`-th point of Halton's sequence in `base`: points that fill a range without clumping, the same every time.
    private static func halton(_ index: Int, _ base: Int) -> Double {
        var (result, fraction, rest) = (0.0, 1.0, index)
        while rest > 0 {
            fraction /= Double(base)
            result += fraction * Double(rest % base)
            rest /= base
        }
        return result
    }
}

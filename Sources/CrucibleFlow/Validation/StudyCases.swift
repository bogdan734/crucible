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

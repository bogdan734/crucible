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

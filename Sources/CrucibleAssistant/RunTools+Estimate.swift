import CrucibleCore
import CrucibleStudy
import Foundation

extension ToolBox {
    /// A fast model's guess from the project's runs (S13): what a run would give for the model as it is now, at once.
    static let estimate = Tool(
        spec: ToolSpec(
            name: "estimate",
            description: "A fast model's instant guess of a run's number (a metric such as cd, drag or hottest) for the model as it is now, "
                + "learned from this project's runs of the same target and fidelity that differ only in numbers: the guess, the band a run's "
                + "result would fall in 95 times in 100, the runs it learned from and, from ten runs on, how well it guessed runs it did not "
                + "see. Where the runs never went, or after a change they never made, it refuses: run instead. Use it to screen changes "
                + "before a slow run, never as a run's number.",
            parameters: schema(
                [
                    "metric": "the run's number to guess, as cd", "target": "tunnel id; the first tunnel when not given",
                    "fidelity": "look, work, fine or reference; the one with the most such runs when not given",
                ],
                required: ["metric"]))
    ) { box, arguments, _ in
        guard let metric = arguments["metric"]?.string else { throw Failure("give metric, as cd") }
        let target: ComponentID
        if arguments["target"]?.string != nil {
            target = try box.component(arguments, "target").id
        } else if let tunnel = box.store.graph.components.values.filter({ $0.kind == "wind_tunnel" }).map(\.id).min() {
            target = tunnel
        } else {
            throw Failure("there is no wind tunnel; give target")
        }
        let measured = box.store.runs.filter { $0.target == target && $0.result.metrics[metric] != nil }
        let fidelity: Fidelity
        if let asked = arguments["fidelity"]?.string {
            guard let chosen = Fidelity(rawValue: asked) else { throw Failure("fidelity is look, work, fine or reference") }
            fidelity = chosen
        } else if let most = Dictionary(grouping: measured, by: \.result.fidelity).max(by: { $0.value.count < $1.value.count })?.key {
            fidelity = most
        } else {
            throw Failure("the project has no runs of \(target.raw) that measured \(metric) yet")
        }
        guard let like = measured.last(where: { $0.result.fidelity == fidelity }), let unit = like.result.metrics[metric]?.unit else {
            throw Failure("the project has no \(fidelity.rawValue) runs of \(target.raw) that measured \(metric)")
        }
        do {
            let data = try RunDataset.make(box.store.runs, target: target, fidelity: fidelity, metric: metric, registry: box.store.registry)
            let row = try data.row(of: box.store.graph, like: like, registry: box.store.registry)
            let model = try Surrogate.fit(data)
            for (path, (value, range)) in zip(data.inputs, zip(row, model.range)) where !range.contains(value) {
                throw Failure("\(path) is \(value) now, but the runs went from \(range.lowerBound) to \(range.upperBound): run there instead")
            }
            let guess = model.predict(row)
            var answer: [String: JSONValue] = [
                "estimate": .string(box.text(Measured(guess.mean, unit))),
                "band95": .string("\(box.text(Measured(guess.mean - 2 * guess.spread, unit))) to \(box.text(Measured(guess.mean + 2 * guess.spread, unit)))"),
                "runs": .number(Double(data.y.count)), "fidelity": .string(fidelity.rawValue),
                "inputs": .object(Dictionary(uniqueKeysWithValues: zip(data.inputs, row).map { ($0.description, JSONValue.number($1)) })),
                "trust": .string("A fast model's guess from \(data.y.count) runs of this project, not a run: for a number to rely on, run."),
            ]
            if data.y.count >= 10 {
                let check = try SurrogateCheck.of(data, folds: 5)
                answer["unseenError"] = .string(String(format: "%.2g%%", check.meanError * 100))
                answer["unseenInsideBand"] = .string(String(format: "%.0f%%", check.covered * 100))
            }
            return .object(answer)
        } catch let failure as RunDataset.Failure {
            throw Failure(failure.description)
        }
    }
}

import CrucibleCore
import CrucibleStudy
import Foundation

extension ToolBox {
    /// The values of parameters that make a run's number best (S13): a fast model taught by a few runs is searched, and only what looks
    /// best is run for real.
    static let optimize = Tool(
        spec: ToolSpec(
            name: "optimize",
            description: "Find the values of parameters that make a run's number best, as the length of a body that makes its drag least: "
                + "a few runs spread over the ranges teach a fast model, a search goes over the model, only the best few of its guesses are "
                + "run for real, and the model learns again. About 18 runs (runs: 8 to 40), each as long as a run of that fidelity (look "
                + "about half a minute, work several minutes): tell the person how long it will take before you start. Sets the best "
                + "values found in the model (undo takes them back), keeps every run in the project and answers with the best values, the "
                + "number there and how many runs it took.",
            parameters: schema(
                [
                    "metric": "the run's number to make best, as cd", "goal": "minimize (the default) or maximize",
                    "target": "tunnel id; the first tunnel when not given", "fidelity": "look (the default), work, fine or reference",
                ],
                required: ["metric", "parameters"],
                extra: [
                    "parameters": [
                        "type": "array", "description": "the numbers to search, each from its least value to its greatest, with units as typed",
                        "items": [
                            "type": "object",
                            "properties": [
                                "component": ["type": "string", "description": "component id"], "key": ["type": "string", "description": "parameter key"],
                                "from": ["type": "string", "description": "least value, as 0.5 m"], "to": ["type": "string", "description": "greatest value, as 3 m"],
                            ],
                            "required": ["component", "key", "from", "to"],
                        ],
                    ],
                    "runs": ["type": "integer", "description": "how many runs at most to spend, 8 to 40; 18 when not given"],
                ]))
    ) { box, arguments, turn in try await box.searchBest(arguments, turn: turn) }

    private func searchBest(_ arguments: JSONValue, turn: UUID) async throws -> JSONValue {
        let box = self
        guard let runner = box.runner else { throw Failure("runs are not available here") }
        let metric = try box.string(arguments, "metric"), goal = arguments["goal"]?.string ?? "minimize"
        guard goal == "minimize" || goal == "maximize" else { throw Failure("goal is minimize or maximize") }
        guard let fidelity = Fidelity(rawValue: arguments["fidelity"]?.string ?? "look") else { throw Failure("fidelity is look, work, fine or reference") }
        let target = try box.tunnel(arguments)
        guard case .array(let entries)? = arguments["parameters"], !entries.isEmpty else {
            throw Failure("give parameters: the numbers to search, each with component, key, from and to")
        }
        var searched: [(component: Component, parameter: ParameterSpec)] = [], bounds: [ClosedRange<Double>] = []
        for entry in entries {
            let component = try box.component(entry), parameter = try box.parameter(try box.string(entry, "key"), of: component)
            let path = "\(component.id.raw).\(parameter.key.raw)"
            guard component.formulas[parameter.key] == nil else { throw Failure("\(path) is set by a formula: search the numbers the formula uses") }
            var edges: [Double] = []
            for name in ["from", "to"] {
                guard case .number(let value) = try box.value(try box.string(entry, name), for: parameter) else { throw Failure("\(path) is not a number to search") }
                edges.append(value)
            }
            guard edges[0] < edges[1] else { throw Failure("from must be below to for \(path)") }
            searched.append((component, parameter))
            bounds.append(edges[0]...edges[1])
        }
        let total = min(40, max(8, Int(arguments["runs"]?.number ?? 18)))
        let (initial, picks) = (searched.count + 5, 3)
        let rounds = max(1, (total - initial) / picks), planned = initial + rounds * picks
        let originals = searched.map { box.store.graph.value(of: $0.component.id, key: $0.parameter.key, registry: box.store.registry) }
        func setting(_ values: [ParamValue?]) -> Command {
            .batch(zip(searched, values).compactMap { entry, value in value.map { .set(entry.component.id, entry.parameter.key, $0) } })
        }
        var (count, unit) = (0, UnitSymbol("1"))
        let outcome: Screening.Outcome
        do {
            outcome = try await Screening(bounds: bounds, seed: 1).minimize(
                initial: initial, rounds: rounds, picks: picks, cost: { _, result in goal == "maximize" ? -result : result }
            ) { point in
                count += 1
                box.report("Прогон \(count) из \(planned)")
                do throws(ModelError) { try box.store.apply(setting(point.map { .number($0) }), origin: .assistant(turn: turn)) } catch { throw Failure(box.describe(error)) }
                let record: RunRecord
                do { record = try await runner(target, fidelity) } catch { throw Failure("the run failed: \(error)") }
                guard let measured = record.result.metrics[metric] else {
                    throw Failure("the run has no \(metric); it has: \(record.result.metrics.keys.sorted().joined(separator: ", "))")
                }
                unit = measured.unit
                return measured.value
            }
        } catch {
            _ = try? box.store.apply(setting(originals), origin: .assistant(turn: turn))
            throw error
        }
        _ = try? box.store.apply(setting(originals), origin: .assistant(turn: turn))
        try box.apply(
            setting(outcome.point.map { .number($0) }), turn: turn, component: searched[0].component.id,
            note: "Лучшие значения из \(outcome.runs) прогонов")
        var best: [String: JSONValue] = [:]
        for (entry, value) in zip(searched, outcome.point) {
            best["\(entry.component.id.raw).\(entry.parameter.key.raw)"] = .string(box.text(.number(value), of: entry.parameter))
        }
        return [
            "best": .object(best), "metric": .string(box.text(Measured(outcome.result, unit))), "goal": .string(goal), "runs": .number(Double(outcome.runs)),
            "fidelity": .string(fidelity.rawValue),
            "trust": .string("The best of \(outcome.runs) runs of this project, found by a fast model's search: the number is a run's, and the "
                + "values between the runs are the model's guess. " + ToolBox.trust(fidelity)),
        ]
    }
}

import CrucibleCore
import Foundation

/// Tools that blow the wind tunnel and read and compare the runs the project keeps.
extension ToolBox {
    /// Runs a simulation of the project and keeps its record, as the window's run button does, so the run shows
    /// in the window while it goes.
    public typealias Runner = @MainActor (_ target: ComponentID, _ fidelity: Fidelity) async throws -> RunRecord

    static var runTools: [Tool] { [run, getRun, compareRuns, estimate, optimize] }

    private static let run = Tool(
        spec: ToolSpec(
            name: "run",
            description: "Blow the wind tunnel over the model and wait for its numbers. Fidelity look takes about half a "
                + "minute, work several minutes, fine far longer; reference runs OpenFOAM (a mesh fitted to the body, k-omega SST), "
                + "the most trustworthy numbers with the mesh's cells, the residuals and the seconds, and takes an hour or more "
                + "for a car: use look unless asked otherwise. The tunnel is full of air unless its medium is set to water, glycerin "
                + "or an engine oil (oil_5w30): the flow then has the liquid's density and viscosity at the tunnel's temperature. A "
                + "body with heat (W) and conductivity gives off heat in a reference run, which then also tells heat (W into the "
                + "flow), hottest (its hottest point) and thermalResistance (K/W from that point to the flow).",
            parameters: schema(
                ["target": "tunnel id; the first tunnel when not given", "fidelity": "look, work, fine or reference"],
                required: []))
    ) { box, arguments, _ in
        guard let runner = box.runner else { throw Failure("runs are not available here") }
        guard let fidelity = Fidelity(rawValue: arguments["fidelity"]?.string ?? "look") else {
            throw Failure("fidelity is look, work, fine or reference")
        }
        let target = try box.tunnel(arguments)
        let record: RunRecord
        do { record = try await runner(target, fidelity) } catch { throw Failure("the run failed: \(error)") }
        return box.summary(of: record)
    }

    private static let getRun = Tool(
        spec: ToolSpec(
            name: "get_run",
            description: "The numbers of a run the project keeps, by its number (1 is the oldest); the latest when none.",
            parameters: schema([:], required: [], extra: ["run": ["type": "integer", "description": "run number"]]))
    ) { box, arguments, _ in
        box.summary(of: try box.record(arguments["run"]))
    }

    private static let compareRuns = Tool(
        spec: ToolSpec(
            name: "compare_runs",
            description: "How the numbers of run b differ from run a, and which parameters changed between them.",
            parameters: schema(
                [:], required: ["a", "b"],
                extra: ["a": ["type": "integer", "description": "first run number"], "b": ["type": "integer", "description": "second run number"]]))
    ) { box, arguments, _ in
        let (a, b) = (try box.record(arguments["a"]), try box.record(arguments["b"]))
        var metrics: [String: JSONValue] = [:]
        for (name, first) in a.result.metrics {
            guard let second = b.result.metrics[name] else { continue }
            var row: [String: JSONValue] = ["a": .string(box.text(first)), "b": .string(box.text(second))]
            if first.value != 0 { row["change"] = .string(String(format: "%+.3g%%", (second.value - first.value) / abs(first.value) * 100)) }
            metrics[name] = .object(row)
        }
        return ["metrics": .object(metrics), "changes": .array(box.changes(from: a.model, to: b.model).map { .string($0) })]
    }

    /// The tunnel an argument `target` names, or the first tunnel when it is not given.
    func tunnel(_ arguments: JSONValue) throws -> ComponentID {
        if arguments["target"]?.string != nil { return try component(arguments, "target").id }
        guard let tunnel = store.graph.components.values.filter({ $0.kind == "wind_tunnel" }).map(\.id).min() else {
            throw Failure("there is no wind tunnel; give target")
        }
        return tunnel
    }

    /// The run `number` (1 is the oldest), or the latest when the argument is missing.
    func record(_ number: JSONValue?) throws -> RunRecord {
        let runs = store.runs
        guard !runs.isEmpty else { throw Failure("the project has no runs yet") }
        guard let number else { return runs[runs.count - 1] }
        guard let index = number.number.map({ Int($0) }), (1...runs.count).contains(index) else {
            throw Failure("runs are numbered 1 to \(runs.count)")
        }
        return runs[index - 1]
    }

    func summary(of record: RunRecord) -> JSONValue {
        let number = (store.runs.firstIndex { $0.id == record.id } ?? store.runs.count) + 1
        var fields: [String: JSONValue] = [
            "run": .number(Double(number)), "label": .string(record.label), "fidelity": .string(record.result.fidelity.rawValue),
            "metrics": .object(record.result.metrics.mapValues { .string(text($0)) }),
        ]
        if record.result.kind == "tunnel" { fields["trust"] = .string(Self.trust(record.result.fidelity)) }
        return .object(fields)
    }

    /// How far a tunnel run's numbers hold, by what each way of running measured against tunnels (PLAN, S7 and S7b).
    static func trust(_ fidelity: Fidelity) -> String {
        fidelity == .reference
            ? "OpenFOAM, k-omega SST on a mesh fitted to the body: the NACA 0012 at 10 degrees within 2 % of Ladson's lift and drag, "
                + "the Ahmed body's drag 10 % high at 25 degrees and 19 % high at 35 degrees, where its wake separates wholly. Heat: a "
                + "heated ball at Re 100 within 0.4 % of Yuge's measured Nusselt number; in turbulent air, with thin cells laid on the body's "
                + "faces, 3 % below the mean of three sets of measurements at Re 10 000 and 7 % above at Re 50 000."
            : "Lattice draft, fast: right for slow flows that stay on the body (the cavity, a cylinder at Re 20), but a body whose "
                + "flow separates drags 2-3 times too much (the Ahmed body 0.67-0.71 against 0.29 and 0.26 measured). Compare drafts "
                + "with each other; for numbers to rely on, run fidelity reference (OpenFOAM)."
    }

    func text(_ measured: Measured) -> String {
        let unit = UnitFormatter(lang: lang).label(for: measured.unit)
        var text = String(format: "%.4g", measured.value) + (unit.isEmpty ? "" : " " + unit)
        if let uncertainty = measured.uncertainty { text += String(format: " ± %.2g", uncertainty) }
        return text
    }

    /// Parameters whose values differ between two models, components added (+) and removed (−); a dozen at most.
    func changes(from old: ModelGraph, to new: ModelGraph) -> [String] {
        var lines: [String] = []
        for id in Set(old.components.keys).union(new.components.keys).sorted() {
            guard let before = old.components[id] else { lines.append("+\(id.raw)"); continue }
            guard let after = new.components[id] else { lines.append("−\(id.raw)"); continue }
            guard before.kind == after.kind, let spec = store.registry.spec(after.kind) else {
                lines.append("\(id.raw): \(before.kind) → \(after.kind)")
                continue
            }
            for parameter in spec.parameters + after.custom.compactMap(\.spec) {
                guard let a = old.value(of: id, key: parameter.key, registry: store.registry),
                    let b = new.value(of: id, key: parameter.key, registry: store.registry), a != b
                else { continue }
                lines.append("\(id.raw).\(parameter.key.raw): \(text(a, of: parameter)) → \(text(b, of: parameter))")
            }
        }
        return Array(lines.prefix(12))
    }
}

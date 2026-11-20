import CrucibleCore

/// A parameter of a component, as an input of a fast model.
public struct ParameterPath: Hashable, Sendable, CustomStringConvertible {
    public let component: ComponentID
    public let key: ParamKey

    public init(component: ComponentID, key: ParamKey) { (self.component, self.key) = (component, key) }

    public var description: String { "\(component.raw).\(key.raw)" }
}

/// What a project's runs of one model at one fidelity tell: the numbers that changed between them, in SI as the model resolves them
/// (formulas and defaults included), each run's row against one of its results.
public struct RunDataset: Sendable, Equatable {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
    }

    public let inputs: [ParameterPath]
    /// One row per run, the inputs in their order.
    public let x: [[Double]]
    public let y: [Double]

    /// A family's table measured outside a project's runs, as a check of a fast model against a solver does.
    public init(inputs: [ParameterPath], x: [[Double]], y: [Double]) { (self.inputs, self.x, self.y) = (inputs, x, y) }

    /// The runs of `target` at `fidelity` among `records`, in their order. A run without `metric`, a component in only some of the
    /// runs and a change in anything but a number are refused: such runs are not one family a model can learn.
    public static func make(
        _ records: [RunRecord], target: ComponentID, fidelity: Fidelity, metric: String, registry: ComponentRegistry
    ) throws(Failure) -> RunDataset {
        let family = records.filter { $0.target == target && $0.result.fidelity == fidelity }
        var y: [Double] = []
        for record in family {
            guard let value = record.result.metrics[metric]?.value else { throw Failure(description: "the run «\(record.label)» has no \(metric)") }
            y.append(value)
        }
        var inputs: [ParameterPath] = [], columns: [[Double]] = []
        let ids = Set(family.flatMap(\.model.components.keys)).sorted { $0.raw < $1.raw }
        for id in ids {
            let kinds = Set(family.map { $0.model.components[id]?.kind })
            guard kinds.count == 1, let kind = kinds.first ?? nil else { throw Failure(description: "\(id.raw) is not the same in every run") }
            for parameter in registry.spec(kind)?.parameters ?? [] {
                let values = family.map { $0.model.value(of: id, key: parameter.key, registry: registry) }
                guard Set(values).count > 1 else { continue }
                let path = ParameterPath(component: id, key: parameter.key)
                let numbers = values.compactMap(number)
                guard numbers.count == values.count else {
                    throw Failure(description: "the runs differ in \(path), which is not a number: compare runs that share it")
                }
                inputs.append(path)
                columns.append(numbers)
            }
        }
        guard !inputs.isEmpty else { throw Failure(description: "the runs share every number: nothing to learn from") }
        return RunDataset(inputs: inputs, x: family.indices.map { row in columns.map { $0[row] } }, y: y)
    }

    /// The inputs' values in `graph`, a model that must otherwise be the one `family` (any run of the dataset) ran: a part added or
    /// taken away, or a change in anything the runs never varied, is refused, since the fast model never learned it.
    public func row(of graph: ModelGraph, like family: RunRecord, registry: ComponentRegistry) throws(Failure) -> [Double] {
        var values: [ParameterPath: Double] = [:]
        for id in Set(graph.components.keys).union(family.model.components.keys).sorted(by: { $0.raw < $1.raw }) {
            guard let kind = graph.components[id]?.kind, kind == family.model.components[id]?.kind else {
                throw Failure(description: "\(id.raw) has changed since the runs: they cannot tell about it")
            }
            for parameter in registry.spec(kind)?.parameters ?? [] {
                let path = ParameterPath(component: id, key: parameter.key), now = graph.value(of: id, key: parameter.key, registry: registry)
                if inputs.contains(path) {
                    guard let number = Self.number(now) else { throw Failure(description: "\(path) is not a number now") }
                    values[path] = number
                } else if now != family.model.value(of: id, key: parameter.key, registry: registry) {
                    throw Failure(description: "\(path) has changed since the runs, which never varied it: they cannot tell about it")
                }
            }
        }
        return inputs.compactMap { values[$0] }
    }

    private static func number(_ value: ParamValue?) -> Double? {
        switch value {
        case .number(let number): number
        case .integer(let integer): Double(integer)
        default: nil
        }
    }
}

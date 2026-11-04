public struct Applied: Sendable {
    public let graph: ModelGraph
    public let inverse: Command
    public let warnings: [Warning]
}

extension ModelGraph {
    /// Returns the changed graph and the command that undoes the change. `self` is never modified,
    /// so a failure anywhere in a batch leaves nothing half-applied.
    /// Formulas are checked once on the result, so a batch may pass through states where one does not evaluate.
    public func applying(_ command: Command, registry: ComponentRegistry) throws(ModelError) -> Applied {
        let applied = try applyingUnchecked(command, registry)
        if applied.graph.components.values.contains(where: { !$0.formulas.isEmpty }) {
            try applied.graph.checkFormulas(registry: registry)
        }
        return applied
    }

    private func applyingUnchecked(_ command: Command, _ registry: ComponentRegistry) throws(ModelError) -> Applied {
        switch command {
        case let .set(id, key, value): return try applySet(id, key, value, registry)
        case let .add(component): return try applyAdd(component, registry)
        case let .remove(id): return try applyRemove(id)
        case let .replace(id, replacement): return try applyReplace(id, replacement, registry)
        case let .connect(a, b): return try applyConnect(a, b, registry)
        case let .disconnect(a, b): return try applyDisconnect(a, b)
        case let .rename(id, name): return try applyRename(id, name)
        case let .setFormula(id, key, formula): return try applySetFormula(id, key, formula, registry)
        case let .addParameter(id, parameter): return try applyAddParameter(id, parameter, registry)
        case let .removeParameter(id, key): return try applyRemoveParameter(id, key)
        case let .move(id, parent): return try applyMove(id, parent)
        case let .batch(commands): return try applyBatch(commands, registry)
        }
    }

    private func applySet(
        _ id: ComponentID, _ key: ParamKey, _ value: ParamValue, _ registry: ComponentRegistry
    ) throws(ModelError) -> Applied {
        guard var component = components[id] else { throw .unknownComponent(id) }
        guard registry.spec(component.kind) != nil else { throw .unknownKind(component.kind) }
        guard let parameter = parameter(key, of: component, registry: registry) else { throw .unknownParameter(id, key) }
        let warning = try Self.validate(value, for: parameter, of: id)
        let before = component
        let old = component.values[key] ?? parameter.defaultValue
        component.values[key] = value
        component.formulas[key] = nil
        var next = self
        next.components[id] = component
        let inverse: Command = before.formulas[key] == nil ? .set(id, key, old) : .replace(id, with: before)
        return Applied(graph: next, inverse: inverse, warnings: warning.map { [$0] } ?? [])
    }

    private func applySetFormula(
        _ id: ComponentID, _ key: ParamKey, _ formula: Formula?, _ registry: ComponentRegistry
    ) throws(ModelError) -> Applied {
        guard var component = components[id] else { throw .unknownComponent(id) }
        guard let parameter = parameter(key, of: component, registry: registry) else { throw .unknownParameter(id, key) }
        guard case .number = parameter.domain else { throw .formulaNotNumeric(id, key) }
        let before = component
        if let formula {
            component.formulas[key] = formula
        } else {
            guard component.formulas[key] != nil else { return Applied(graph: self, inverse: .batch([]), warnings: []) }
            // Removing a formula keeps what it computed.
            if let current = value(of: id, key: key, registry: registry) { component.values[key] = current }
            component.formulas[key] = nil
        }
        var next = self
        next.components[id] = component
        return Applied(graph: next, inverse: .replace(id, with: before), warnings: [])
    }

    private func applyAddParameter(
        _ id: ComponentID, _ added: CustomParameter, _ registry: ComponentRegistry
    ) throws(ModelError) -> Applied {
        guard var component = components[id] else { throw .unknownComponent(id) }
        guard Formula.isName(added.key.raw) else { throw .invalidParameterKey(added.key) }
        guard parameter(added.key, of: component, registry: registry) == nil else { throw .duplicateParameter(id, added.key) }
        guard added.spec != nil else { throw .unknownUnit(added.unit.id) }
        let before = component
        component.custom.append(added)
        component.values[added.key] = .number(added.value)
        var next = self
        next.components[id] = component
        return Applied(graph: next, inverse: .replace(id, with: before), warnings: [])
    }

    private func applyRemoveParameter(_ id: ComponentID, _ key: ParamKey) throws(ModelError) -> Applied {
        guard var component = components[id] else { throw .unknownComponent(id) }
        guard component.custom.contains(where: { $0.key == key }) else { throw .notCustomParameter(id, key) }
        let before = component
        component.custom.removeAll { $0.key == key }
        component.values[key] = nil
        component.formulas[key] = nil
        var next = self
        next.components[id] = component
        return Applied(graph: next, inverse: .replace(id, with: before), warnings: [])
    }

    private func applyMove(_ id: ComponentID, _ parent: ComponentID?) throws(ModelError) -> Applied {
        guard var component = components[id] else { throw .unknownComponent(id) }
        if let parent {
            guard components[parent] != nil else { throw .unknownParent(parent) }
            guard !subtree(of: id).contains(parent) else { throw .cyclicParent(id) }
        }
        let old = component.parent
        component.parent = parent
        var next = self
        next.components[id] = component
        return Applied(graph: next, inverse: .move(id, parent: old), warnings: [])
    }

    private func applyAdd(_ component: Component, _ registry: ComponentRegistry) throws(ModelError) -> Applied {
        guard components[component.id] == nil else { throw .duplicateComponent(component.id) }
        if let parent = component.parent, components[parent] == nil { throw .unknownParent(parent) }
        let (normalized, warnings) = try Self.normalized(component, registry)
        var next = self
        next.components[component.id] = normalized
        return Applied(graph: next, inverse: .remove(component.id), warnings: warnings)
    }

    private func applyRemove(_ id: ComponentID) throws(ModelError) -> Applied {
        guard components[id] != nil else { throw .unknownComponent(id) }
        let doomed = subtree(of: id)
        let doomedSet = Set(doomed)
        let lostLinks = connections.filter {
            doomedSet.contains($0.from.component) || doomedSet.contains($0.to.component)
        }
        var next = self
        for removed in doomed { next.components[removed] = nil }
        next.connections.removeAll { lostLinks.contains($0) }
        let restore: [Command] =
            doomed.compactMap { components[$0] }.map { .add($0) } + lostLinks.map { .connect($0.from, $0.to) }
        return Applied(graph: next, inverse: .batch(restore), warnings: [])
    }

    private func applyReplace(
        _ id: ComponentID, _ replacement: Component, _ registry: ComponentRegistry
    ) throws(ModelError) -> Applied {
        guard let old = components[id] else { throw .unknownComponent(id) }
        guard replacement.id == id, replacement.parent == old.parent else { throw .replacementMismatch(id) }
        guard let oldSpec = registry.spec(old.kind) else { throw .unknownKind(old.kind) }
        let (normalized, warnings) = try Self.normalized(replacement, registry)
        guard let newSpec = registry.spec(normalized.kind) else { throw .unknownKind(normalized.kind) }

        func survives(_ end: PortRef) -> Bool {
            guard end.component == id else { return true }
            guard let was = oldSpec.port(end.port), let now = newSpec.port(end.port) else { return false }
            return was.kind == now.kind
        }
        let dropped = connections.filter { !(survives($0.from) && survives($0.to)) }
        var next = self
        next.components[id] = normalized
        next.connections.removeAll { dropped.contains($0) }
        let inverse = Command.batch([.replace(id, with: old)] + dropped.map { .connect($0.from, $0.to) })
        return Applied(graph: next, inverse: inverse, warnings: warnings)
    }

    private func applyConnect(_ a: PortRef, _ b: PortRef, _ registry: ComponentRegistry) throws(ModelError) -> Applied {
        let kindA = try portKind(a, registry)
        let kindB = try portKind(b, registry)
        guard kindA == kindB else { throw .portKindMismatch(a, b) }
        guard a != b else { throw .selfConnection(a) }
        let connection = Connection(a, b)
        guard !connections.contains(connection) else { throw .alreadyConnected(a, b) }
        var next = self
        next.connections = (connections + [connection]).sorted()
        return Applied(graph: next, inverse: .disconnect(a, b), warnings: [])
    }

    private func applyDisconnect(_ a: PortRef, _ b: PortRef) throws(ModelError) -> Applied {
        let connection = Connection(a, b)
        guard connections.contains(connection) else { throw .notConnected(a, b) }
        var next = self
        next.connections.removeAll { $0 == connection }
        return Applied(graph: next, inverse: .connect(a, b), warnings: [])
    }

    private func applyRename(_ id: ComponentID, _ name: String) throws(ModelError) -> Applied {
        guard var component = components[id] else { throw .unknownComponent(id) }
        let old = component.name
        component.name = name
        var next = self
        next.components[id] = component
        return Applied(graph: next, inverse: .rename(id, old), warnings: [])
    }

    private func applyBatch(_ commands: [Command], _ registry: ComponentRegistry) throws(ModelError) -> Applied {
        var graph = self
        var inverses: [Command] = []
        var warnings: [Warning] = []
        for command in commands {
            let applied = try graph.applyingUnchecked(command, registry)
            graph = applied.graph
            inverses.append(applied.inverse)
            warnings += applied.warnings
        }
        return Applied(graph: graph, inverse: .batch(inverses.reversed()), warnings: warnings)
    }

    private func portKind(_ ref: PortRef, _ registry: ComponentRegistry) throws(ModelError) -> PortKind {
        guard let component = components[ref.component] else { throw .unknownComponent(ref.component) }
        guard let spec = registry.spec(component.kind) else { throw .unknownKind(component.kind) }
        guard let port = spec.port(ref.port) else { throw .unknownPort(ref) }
        return port.kind
    }

    private static func validate(
        _ value: ParamValue, for parameter: ParameterSpec, of id: ComponentID
    ) throws(ModelError) -> Warning? {
        switch parameter.domain.check(value) {
        case .ok: return nil
        case .outsideTypical(let typical): return Warning(component: id, key: parameter.key, typical: typical)
        case .outOfRange(let allowed): throw .outOfRange(id, parameter.key, allowed: allowed)
        case .outOfIntegerRange(let allowed): throw .outOfIntegerRange(id, parameter.key, allowed: allowed)
        case .unknownChoice(let options): throw .unknownChoice(id, parameter.key, options: options)
        case .pointCount(let allowed): throw .pointCount(id, parameter.key, allowed: allowed)
        case .typeMismatch: throw .typeMismatch(id, parameter.key)
        }
    }

    /// Checks every given value and fills in the defaults, so a stored component always has all its keys.
    private static func normalized(
        _ component: Component, _ registry: ComponentRegistry
    ) throws(ModelError) -> (Component, [Warning]) {
        guard let spec = registry.spec(component.kind) else { throw .unknownKind(component.kind) }
        var keys = Set(spec.parameters.map(\.key))
        for added in component.custom {
            guard Formula.isName(added.key.raw) else { throw .invalidParameterKey(added.key) }
            guard keys.insert(added.key).inserted else { throw .duplicateParameter(component.id, added.key) }
            guard added.spec != nil else { throw .unknownUnit(added.unit.id) }
        }
        let specs = spec.parameters + component.custom.compactMap(\.spec)
        func parameter(_ key: ParamKey) -> ParameterSpec? { specs.first { $0.key == key } }
        var result = component
        var warnings: [Warning] = []
        for key in component.values.keys.sorted() {
            guard let parameter = parameter(key) else { throw .unknownParameter(component.id, key) }
            if let warning = try validate(component.values[key]!, for: parameter, of: component.id) {
                warnings.append(warning)
            }
        }
        for key in component.formulas.keys.sorted() {
            guard let parameter = parameter(key) else { throw .unknownParameter(component.id, key) }
            guard case .number = parameter.domain else { throw .formulaNotNumeric(component.id, key) }
        }
        for parameter in specs where result.values[parameter.key] == nil {
            result.values[parameter.key] = parameter.defaultValue
        }
        return (result, warnings)
    }
}

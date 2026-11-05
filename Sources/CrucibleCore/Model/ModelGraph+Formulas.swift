extension ModelGraph {
    /// The spec of `key` on the component: from its kind, or made from a parameter the owner added.
    public func parameter(_ key: ParamKey, of component: Component, registry: ComponentRegistry) -> ParameterSpec? {
        registry.spec(component.kind)?.parameter(key) ?? component.custom.first { $0.key == key }?.spec
    }

    /// The spec a word stands for on the component: the key itself, a key spelled loosely (`size_z`, `Size Z`), or
    /// the one parameter that has this word as a name in some language. Nil when none fits or several do.
    public func parameter(named word: String, of component: Component, registry: ComponentRegistry) -> ParameterSpec? {
        if let exact = parameter(ParamKey(word), of: component, registry: registry) { return exact }
        func squashed(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let wanted = TextNormalizer.words(word)
        guard !wanted.isEmpty else { return nil }
        let candidates = (registry.spec(component.kind)?.parameters ?? []) + component.custom.compactMap(\.spec)
        let matches = candidates.filter { parameter in
            squashed(parameter.key.raw) == squashed(word) || parameter.names.values.joined().contains { TextNormalizer.words($0) == wanted }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Every formula evaluates, gives the parameter's dimension and stays inside its hard range.
    /// `applying` runs this after each command; a project read from disk should run it once.
    public func checkFormulas(registry: ComponentRegistry) throws(ModelError) {
        for id in components.keys.sorted() {
            let component = components[id]!
            for key in component.formulas.keys.sorted() {
                guard let parameter = parameter(key, of: component, registry: registry),
                    case let .number(dimension, _, hard, _) = parameter.domain
                else { throw .formulaNotNumeric(id, key) }
                let result: Quantity
                do throws(FormulaError) {
                    result = try quantity(of: id, key: key, registry: registry, path: [])
                } catch {
                    // A cycle is reported where it starts, not at a formula that merely reads it.
                    if case .cycle(let names) = error, let first = names.first, let dot = first.lastIndex(of: ".") {
                        throw .formula(
                            ComponentID(String(first[..<dot])), ParamKey(String(first[first.index(after: dot)...])), error)
                    }
                    throw .formula(id, key, error)
                }
                guard result.dimension == dimension else {
                    throw .formula(id, key, .dimensionMismatch(expected: dimension, got: result.dimension))
                }
                guard hard.contains(result.si) else { throw .outOfRange(id, key, allowed: hard) }
            }
        }
    }

    /// The parameter as a quantity, its formula evaluated; `path` lists the `id.key` formulas being evaluated.
    func quantity(
        of id: ComponentID, key: ParamKey, registry: ComponentRegistry, path: [String]
    ) throws(FormulaError) -> Quantity {
        let label = "\(id.raw).\(key.raw)"
        guard let component = components[id], let parameter = parameter(key, of: component, registry: registry) else {
            throw .unknownName(label)
        }
        let dimension: Dimension
        switch parameter.domain {
        case .number(let numberDimension, _, _, _): dimension = numberDimension
        case .integer: dimension = .dimensionless
        default: throw .notANumber(label)
        }
        if let formula = component.formulas[key] {
            if let start = path.firstIndex(of: label) { throw .cycle(Array(path[start...]) + [label]) }
            return try formula.evaluate { (name: String) throws(FormulaError) -> Quantity in
                try resolve(name, from: id, registry: registry, path: path + [label])
            }
        }
        switch component.values[key] ?? parameter.defaultValue {
        case .number(let value): return Quantity(si: value, dimension: dimension)
        case .integer(let value): return Quantity(si: Double(value), dimension: .dimensionless)
        default: throw .notANumber(label)
        }
    }

    /// `id.key` names one component; a plain name is looked for on `id`, then on its ancestors.
    private func resolve(
        _ name: String, from id: ComponentID, registry: ComponentRegistry, path: [String]
    ) throws(FormulaError) -> Quantity {
        if let dot = name.lastIndex(of: ".") {
            let owner = ComponentID(String(name[..<dot]))
            guard components[owner] != nil else { throw .unknownName(name) }
            return try quantity(of: owner, key: ParamKey(String(name[name.index(after: dot)...])), registry: registry, path: path)
        }
        let key = ParamKey(name)
        var current: ComponentID? = id
        while let candidate = current, let component = components[candidate] {
            if parameter(key, of: component, registry: registry) != nil {
                return try quantity(of: candidate, key: key, registry: registry, path: path)
            }
            current = component.parent
        }
        throw .unknownName(name)
    }
}

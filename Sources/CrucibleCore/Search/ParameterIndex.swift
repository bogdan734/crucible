public struct ParamHit: Equatable, Sendable {
    public let component: ComponentID
    public let key: ParamKey
    public let score: Double
}

/// Finds parameters of the current model by what a person types: any language, typos, half-typed words.
public struct ParameterIndex: Sendable {
    private struct Entry: Sendable {
        let component: ComponentID
        let key: ParamKey
        let aliases: [[String]]
        let componentWords: [String]
    }

    private let entries: [Entry]

    public init(registry: ComponentRegistry, graph: ModelGraph) {
        var entries: [Entry] = []
        for component in graph.components.values.sorted(by: { $0.id < $1.id }) {
            guard let spec = registry.spec(component.kind) else { continue }
            let componentWords = Set(
                ([component.id.raw, component.name] + spec.names.values).flatMap(TextNormalizer.words)
            ).sorted()
            for parameter in spec.parameters {
                let aliases = (parameter.names.values.flatMap { $0 } + [parameter.key.raw.splitCamelCase])
                    .map(TextNormalizer.words)
                entries.append(Entry(component: component.id, key: parameter.key, aliases: aliases, componentWords: componentWords))
            }
        }
        self.entries = entries
    }

    public func search(_ query: String, preferring: ComponentID? = nil, limit: Int = 10) -> [ParamHit] {
        let queryWords = TextNormalizer.words(query)
        guard !queryWords.isEmpty else { return [] }
        var hits: [ParamHit] = []
        for entry in entries {
            var best = 0.0
            for alias in entry.aliases {
                best = max(best, Self.score(queryWords, alias: alias, componentWords: entry.componentWords))
            }
            guard best > 0 else { continue }
            hits.append(ParamHit(component: entry.component, key: entry.key, score: best + (entry.component == preferring ? 0.1 : 0)))
        }
        hits.sort { ($1.score, $0.component, $0.key) < ($0.score, $1.component, $1.key) }
        return Array(hits.prefix(limit))
    }

    /// Every query word must match a word of the alias or of the component; at least one must match the alias.
    private static func score(_ query: [String], alias: [String], componentWords: [String]) -> Double {
        var total = 0.0
        var matchedAlias = false
        for word in query {
            let inAlias = alias.map { match(word, $0) }.max() ?? 0
            let inComponent = componentWords.map { match(word, $0) }.max() ?? 0
            guard max(inAlias, inComponent) > 0 else { return 0 }
            if inAlias > 0 { matchedAlias = true }
            total += max(inAlias, inComponent)
        }
        return matchedAlias ? total / Double(query.count) : 0
    }

    /// 1 for equal words, 0.9 for a half-typed word, less for typos, 0 for no match.
    private static func match(_ word: String, _ candidate: String) -> Double {
        if word == candidate { return 1 }
        if word.count >= 2, candidate.hasPrefix(word) { return 0.9 }
        let allowed = word.count <= 3 ? 0 : (word.count <= 6 ? 1 : 2)
        let distance = TextNormalizer.distance(word, candidate)
        return distance <= allowed ? 1 - 0.2 * Double(distance) : 0
    }
}

extension String {
    /// `compressionRatio` → `compression Ratio`.
    fileprivate var splitCamelCase: String {
        var result = ""
        for character in self {
            if character.isUppercase, !result.isEmpty { result.append(" ") }
            result.append(character)
        }
        return result
    }
}

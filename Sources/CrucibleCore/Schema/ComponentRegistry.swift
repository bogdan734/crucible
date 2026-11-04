public enum SchemaError: Error, Equatable, Sendable {
    case duplicateKind(String)
    case duplicateParameter(kind: String, key: ParamKey)
    case duplicatePort(kind: String, name: String)
    case unknownDisplayUnit(kind: String, key: ParamKey)
    case displayUnitDimensionMismatch(kind: String, key: ParamKey)
    case typicalOutsideHard(kind: String, key: ParamKey)
    case defaultTypeMismatch(kind: String, key: ParamKey)
    case defaultOutsideHard(kind: String, key: ParamKey)
    case choiceDefaultMustBeOption(kind: String, key: ParamKey)
}

/// All known component kinds. Registration rejects a spec that contradicts itself.
public struct ComponentRegistry: Sendable {
    private var specs: [String: ComponentSpec] = [:]

    public init() {}

    public func spec(_ kind: String) -> ComponentSpec? { specs[kind] }

    public var all: [ComponentSpec] { specs.values.sorted { $0.kind < $1.kind } }

    public mutating func register(_ spec: ComponentSpec) throws(SchemaError) {
        guard specs[spec.kind] == nil else { throw .duplicateKind(spec.kind) }
        var keys = Set<ParamKey>()
        for parameter in spec.parameters {
            guard keys.insert(parameter.key).inserted else {
                throw .duplicateParameter(kind: spec.kind, key: parameter.key)
            }
            try Self.validate(parameter, in: spec.kind)
        }
        var portNames = Set<String>()
        for port in spec.ports {
            guard portNames.insert(port.name).inserted else { throw .duplicatePort(kind: spec.kind, name: port.name) }
        }
        specs[spec.kind] = spec
    }

    private static func validate(_ p: ParameterSpec, in kind: String) throws(SchemaError) {
        if case let .number(dimension, display, hard, typical) = p.domain {
            guard let unit = UnitCatalog.definition(for: display) else {
                throw .unknownDisplayUnit(kind: kind, key: p.key)
            }
            guard unit.dimension == dimension else { throw .displayUnitDimensionMismatch(kind: kind, key: p.key) }
            guard hard.contains(typical.lowerBound), hard.contains(typical.upperBound) else {
                throw .typicalOutsideHard(kind: kind, key: p.key)
            }
        }
        switch p.domain.check(p.defaultValue) {
        case .ok, .outsideTypical: break
        case .typeMismatch: throw .defaultTypeMismatch(kind: kind, key: p.key)
        case .outOfRange, .outOfIntegerRange, .pointCount: throw .defaultOutsideHard(kind: kind, key: p.key)
        case .unknownChoice: throw .choiceDefaultMustBeOption(kind: kind, key: p.key)
        }
    }
}

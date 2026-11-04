/// What a port carries; only ports of the same kind connect.
public enum PortKind: String, Codable, Sendable {
    case shaft, fluid, electric, thermal, mount
}

public struct PortSpec: Sendable {
    public let name: String
    public let kind: PortKind

    public init(name: String, kind: PortKind) {
        self.name = name
        self.kind = kind
    }
}

/// A kind of component: its parameters and ports.
public struct ComponentSpec: Sendable {
    public let kind: String
    public let names: [Lang: String]
    public let parameters: [ParameterSpec]
    public let ports: [PortSpec]

    public init(kind: String, names: [Lang: String], parameters: [ParameterSpec] = [], ports: [PortSpec] = []) {
        self.kind = kind
        self.names = names
        self.parameters = parameters
        self.ports = ports
    }

    public func parameter(_ key: ParamKey) -> ParameterSpec? { parameters.first { $0.key == key } }
    public func port(_ name: String) -> PortSpec? { ports.first { $0.name == name } }
}

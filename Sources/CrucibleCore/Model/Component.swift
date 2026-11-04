/// Identity of a component inside a project; also the prefix of chat references such as `engine.compressionRatio`.
public struct ComponentID: StringID {
    public let raw: String
    public init(_ raw: String) { self.raw = raw }
}

/// One part of the model. `values` holds SI numbers and ids; a missing key means the spec default.
public struct Component: Sendable, Identifiable, Equatable {
    public let id: ComponentID
    public var kind: String
    public var name: String
    public var parent: ComponentID?
    public var values: [ParamKey: ParamValue]
    /// Numbers computed from other parameters; a formula wins over the stored value.
    public var formulas: [ParamKey: Formula]
    /// Parameters the owner added on top of the kind.
    public var custom: [CustomParameter]

    public init(
        id: ComponentID, kind: String, name: String, parent: ComponentID? = nil,
        values: [ParamKey: ParamValue] = [:], formulas: [ParamKey: Formula] = [:], custom: [CustomParameter] = []
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.parent = parent
        self.values = values
        self.formulas = formulas
        self.custom = custom
    }
}

/// Formulas and own parameters appear in the file only when there are some, so plain components stay as before.
extension Component: Codable {
    private enum CodingKeys: String, CodingKey { case id, kind, name, parent, values, formulas, custom }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ComponentID.self, forKey: .id)
        kind = try container.decode(String.self, forKey: .kind)
        name = try container.decode(String.self, forKey: .name)
        parent = try container.decodeIfPresent(ComponentID.self, forKey: .parent)
        values = try container.decode([ParamKey: ParamValue].self, forKey: .values)
        formulas = try container.decodeIfPresent([ParamKey: Formula].self, forKey: .formulas) ?? [:]
        custom = try container.decodeIfPresent([CustomParameter].self, forKey: .custom) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(parent, forKey: .parent)
        try container.encode(values, forKey: .values)
        if !formulas.isEmpty { try container.encode(formulas, forKey: .formulas) }
        if !custom.isEmpty { try container.encode(custom, forKey: .custom) }
    }
}

public struct PortRef: Hashable, Comparable, Codable, Sendable {
    public let component: ComponentID
    public let port: String

    public init(_ component: ComponentID, _ port: String) {
        self.component = component
        self.port = port
    }

    public static func < (l: PortRef, r: PortRef) -> Bool {
        (l.component, l.port) < (r.component, r.port)
    }
}

/// An undirected link between two ports; the ends are stored in order so `a-b` equals `b-a`.
public struct Connection: Hashable, Comparable, Codable, Sendable {
    public let from: PortRef
    public let to: PortRef

    public init(_ a: PortRef, _ b: PortRef) {
        (from, to) = a < b ? (a, b) : (b, a)
    }

    public static func < (l: Connection, r: Connection) -> Bool {
        (l.from, l.to) < (r.from, r.to)
    }
}

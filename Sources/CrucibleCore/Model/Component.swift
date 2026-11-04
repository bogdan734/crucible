/// Identity of a component inside a project; also the prefix of chat references such as `engine.compressionRatio`.
public struct ComponentID: StringID {
    public let raw: String
    public init(_ raw: String) { self.raw = raw }
}

/// One part of the model. `values` holds SI numbers and ids; a missing key means the spec default.
public struct Component: Codable, Sendable, Identifiable, Equatable {
    public let id: ComponentID
    public var kind: String
    public var name: String
    public var parent: ComponentID?
    public var values: [ParamKey: ParamValue]

    public init(
        id: ComponentID, kind: String, name: String, parent: ComponentID? = nil,
        values: [ParamKey: ParamValue] = [:]
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.parent = parent
        self.values = values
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

/// The only way to change a model. Every command has an inverse that `ModelGraph.applying` returns.
public enum Command: Codable, Sendable, Equatable {
    case set(ComponentID, ParamKey, ParamValue)
    case add(Component)
    case remove(ComponentID)
    /// The replacement keeps the id and the parent; links survive where the port exists with the same kind.
    case replace(ComponentID, with: Component)
    case connect(PortRef, PortRef)
    case disconnect(PortRef, PortRef)
    case rename(ComponentID, String)
    /// All or nothing.
    case batch([Command])
}

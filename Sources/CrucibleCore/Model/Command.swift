/// The only way to change a model. Every command has an inverse that `ModelGraph.applying` returns.
public enum Command: Codable, Sendable, Equatable {
    /// Also drops a formula on the key.
    case set(ComponentID, ParamKey, ParamValue)
    case add(Component)
    case remove(ComponentID)
    /// The replacement keeps the id and the parent; links survive where the port exists with the same kind.
    case replace(ComponentID, with: Component)
    case connect(PortRef, PortRef)
    case disconnect(PortRef, PortRef)
    case rename(ComponentID, String)
    /// A number computed from other parameters; nil keeps the current value as a plain number.
    case setFormula(ComponentID, ParamKey, Formula?)
    case addParameter(ComponentID, CustomParameter)
    case removeParameter(ComponentID, ParamKey)
    /// Puts the component under another parent, or at the top with nil.
    case move(ComponentID, parent: ComponentID?)
    /// All or nothing.
    case batch([Command])
}

public enum ModelError: Error, Equatable, Sendable {
    case unknownComponent(ComponentID)
    case unknownKind(String)
    case unknownParent(ComponentID)
    case duplicateComponent(ComponentID)
    case replacementMismatch(ComponentID)
    case unknownParameter(ComponentID, ParamKey)
    case typeMismatch(ComponentID, ParamKey)
    case outOfRange(ComponentID, ParamKey, allowed: ClosedRange<Double>)
    case outOfIntegerRange(ComponentID, ParamKey, allowed: ClosedRange<Int>)
    case unknownChoice(ComponentID, ParamKey, options: [String])
    case pointCount(ComponentID, ParamKey, allowed: ClosedRange<Int>)
    case unknownPort(PortRef)
    case portKindMismatch(PortRef, PortRef)
    case selfConnection(PortRef)
    case alreadyConnected(PortRef, PortRef)
    case notConnected(PortRef, PortRef)
    /// The formula on this key does not evaluate after the change.
    case formula(ComponentID, ParamKey, FormulaError)
    case formulaNotNumeric(ComponentID, ParamKey)
    case duplicateParameter(ComponentID, ParamKey)
    case invalidParameterKey(ParamKey)
    case notCustomParameter(ComponentID, ParamKey)
    case unknownUnit(String)
    /// The new parent lies inside the component's own subtree.
    case cyclicParent(ComponentID)
}

/// A value was accepted although it lies outside the usual range of the parameter.
public struct Warning: Equatable, Sendable {
    public let component: ComponentID
    public let key: ParamKey
    public let typical: ClosedRange<Double>

    public init(component: ComponentID, key: ParamKey, typical: ClosedRange<Double>) {
        self.component = component
        self.key = key
        self.typical = typical
    }
}

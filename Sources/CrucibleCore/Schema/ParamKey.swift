/// Name of a parameter inside a component, for example `compressionRatio`.
public struct ParamKey: StringID {
    public let raw: String
    public init(_ raw: String) { self.raw = raw }
}

/// Who the parameter is for: the inspector hides what is above the chosen level.
public enum Level: Int, Comparable, Sendable {
    case novice, engineer, expert

    public static func < (l: Level, r: Level) -> Bool { l.rawValue < r.rawValue }
}

public struct ParameterSpec: Sendable {
    public let key: ParamKey
    public let domain: ParamDomain
    public let defaultValue: ParamValue
    public let names: [Lang: [String]]
    public let doc: [Lang: String]
    public let group: String
    public let level: Level
    public let source: String?

    public init(
        key: ParamKey, domain: ParamDomain, defaultValue: ParamValue, names: [Lang: [String]],
        doc: [Lang: String] = [:], group: String = "", level: Level = .novice, source: String? = nil
    ) {
        self.key = key
        self.domain = domain
        self.defaultValue = defaultValue
        self.names = names
        self.doc = doc
        self.group = group
        self.level = level
        self.source = source
    }
}

import Foundation

/// A string-backed identifier that encodes as a plain JSON string, also when used as a dictionary key.
/// Keys encoded this way become JSON object members, so `sortedKeys` makes the output deterministic.
public protocol StringID: Hashable, Comparable, Codable, Sendable, ExpressibleByStringLiteral,
    CodingKeyRepresentable, CustomStringConvertible
{
    var raw: String { get }
    init(_ raw: String)
}

extension StringID {
    public init(stringLiteral value: String) { self.init(value) }
    public static func < (l: Self, r: Self) -> Bool { l.raw < r.raw }
    public var description: String { raw }

    public init(from decoder: any Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }

    public var codingKey: any CodingKey { StringCodingKey(raw) }
    public init?<T: CodingKey>(codingKey: T) { self.init(codingKey.stringValue) }
}

struct StringCodingKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }

    init(_ value: String) { stringValue = value }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

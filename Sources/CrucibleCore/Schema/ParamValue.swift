/// A parameter value. Numbers are stored in SI.
public enum ParamValue: Hashable, Sendable {
    case number(Double)
    case integer(Int)
    case choice(String)
    case flag(Bool)
    /// A closed 2D outline in metres: the sketch of an extrusion, a revolution or a loft.
    case points([SIMD2<Double>])
    /// Words: a file name, the content hash of an imported mesh.
    case text(String)
}

/// Encoded as a one-member object, `{"number": 2.5}`, so a whole number never turns into an integer on reload.
extension ParamValue: Codable {
    private enum Member: String, CodingKey { case number, integer, choice, flag, points, text }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Member.self)
        if let value = try container.decodeIfPresent(Double.self, forKey: .number) {
            self = .number(value)
        } else if let value = try container.decodeIfPresent(Int.self, forKey: .integer) {
            self = .integer(value)
        } else if let value = try container.decodeIfPresent(String.self, forKey: .choice) {
            self = .choice(value)
        } else if let value = try container.decodeIfPresent(Bool.self, forKey: .flag) {
            self = .flag(value)
        } else if let value = try container.decodeIfPresent([SIMD2<Double>].self, forKey: .points) {
            self = .points(value)
        } else if let value = try container.decodeIfPresent(String.self, forKey: .text) {
            self = .text(value)
        } else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "empty parameter value"))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Member.self)
        switch self {
        case .number(let value): try container.encode(value, forKey: .number)
        case .integer(let value): try container.encode(value, forKey: .integer)
        case .choice(let value): try container.encode(value, forKey: .choice)
        case .flag(let value): try container.encode(value, forKey: .flag)
        case .points(let value): try container.encode(value, forKey: .points)
        case .text(let value): try container.encode(value, forKey: .text)
        }
    }
}

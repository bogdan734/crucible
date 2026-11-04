/// A parameter value. Numbers are stored in SI.
public enum ParamValue: Hashable, Sendable {
    case number(Double)
    case integer(Int)
    case choice(String)
    case flag(Bool)
}

/// Encoded as a one-member object, `{"number": 2.5}`, so a whole number never turns into an integer on reload.
extension ParamValue: Codable {
    private enum Member: String, CodingKey { case number, integer, choice, flag }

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
        }
    }
}

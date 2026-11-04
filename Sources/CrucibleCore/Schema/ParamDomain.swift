public struct ChoiceOption: Equatable, Sendable {
    public let id: String
    public let names: [Lang: [String]]

    public init(id: String, names: [Lang: [String]]) {
        self.id = id
        self.names = names
    }
}

/// What a parameter may hold. `hard` is enforced; `typical` only produces a warning.
public enum ParamDomain: Sendable {
    case number(dimension: Dimension, display: UnitSymbol, hard: ClosedRange<Double>, typical: ClosedRange<Double>)
    case integer(ClosedRange<Int>)
    case choice([ChoiceOption])
    case flag
    /// A sketch: a closed outline of `minPoints...maxPoints` points.
    case profile(minPoints: Int, maxPoints: Int)
    /// Words set by the app, such as which imported file a mesh came from.
    case text
}

public enum ValueCheck: Equatable, Sendable {
    case ok
    case outsideTypical(typical: ClosedRange<Double>)
    case outOfRange(allowed: ClosedRange<Double>)
    case outOfIntegerRange(allowed: ClosedRange<Int>)
    case unknownChoice(options: [String])
    case pointCount(allowed: ClosedRange<Int>)
    case typeMismatch
}

extension ParamDomain {
    /// The option whose id or any name (in any language) equals `text`, ignoring case and diacritics.
    public func choiceID(for text: String) -> String? {
        guard case let .choice(options) = self else { return nil }
        let wanted = TextNormalizer.words(text).joined(separator: " ")
        guard !wanted.isEmpty else { return nil }
        return options.first { option in
            ([option.id] + option.names.values.flatMap { $0 })
                .contains { TextNormalizer.words($0).joined(separator: " ") == wanted }
        }?.id
    }

    public func check(_ value: ParamValue) -> ValueCheck {
        switch (self, value) {
        case let (.number(_, _, hard, typical), .number(v)):
            guard hard.contains(v) else { return .outOfRange(allowed: hard) }
            return typical.contains(v) ? .ok : .outsideTypical(typical: typical)
        case let (.integer(range), .integer(v)):
            return range.contains(v) ? .ok : .outOfIntegerRange(allowed: range)
        case let (.choice(options), .choice(id)):
            return options.contains { $0.id == id } ? .ok : .unknownChoice(options: options.map(\.id))
        case (.flag, .flag):
            return .ok
        case (.text, .text):
            return .ok
        case let (.profile(minPoints, maxPoints), .points(points)):
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return .typeMismatch }
            return (minPoints...maxPoints).contains(points.count) ? .ok : .pointCount(allowed: minPoints...maxPoints)
        default:
            return .typeMismatch
        }
    }
}

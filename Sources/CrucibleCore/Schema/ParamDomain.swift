import Foundation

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
    /// Words a person types: a structure, a source, a table of numbers, the id of a card.
    case words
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

/// Why typed text is no value for a parameter.
public enum InputError: Error, Equatable, Sendable {
    case unit(UnitError)
    case notAnInteger(String)
    case unknownChoice(String)
    case notAFlag(String)
    /// Sketches are drawn and imported names are set by the app.
    case notTyped
}

extension ParamDomain {
    /// The value typed text stands for: a number with or without its unit (the display unit when none), an
    /// integer, an option by id or name, a flag as yes/no, on/off, true/false, 1/0 in any of the three languages, or words.
    public func value(from text: String) throws(InputError) -> ParamValue {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch self {
        case let .number(dimension, display, _, _):
            do {
                return .number(try UnitParser.parse(trimmed, expecting: dimension, defaultUnit: display).si)
            } catch {
                throw .unit(error)
            }
        case .integer:
            guard let number = Int(trimmed) else { throw .notAnInteger(trimmed) }
            return .integer(number)
        case .choice:
            guard let id = choiceID(for: trimmed) else { throw .unknownChoice(trimmed) }
            return .choice(id)
        case .flag:
            let word = TextNormalizer.words(trimmed).joined(separator: " ")
            // As folded by TextNormalizer: і becomes и.
            if ["true", "yes", "on", "1", "да", "вкл", "так", "увимк"].contains(word) { return .flag(true) }
            if ["false", "no", "off", "0", "нет", "выкл", "ни", "вимк"].contains(word) { return .flag(false) }
            throw .notAFlag(trimmed)
        case .words:
            return .text(trimmed)
        case .profile, .text:
            throw .notTyped
        }
    }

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
        case (.text, .text), (.words, .text):
            return .ok
        case let (.profile(minPoints, maxPoints), .points(points)):
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return .typeMismatch }
            return (minPoints...maxPoints).contains(points.count) ? .ok : .pointCount(allowed: minPoints...maxPoints)
        default:
            return .typeMismatch
        }
    }
}

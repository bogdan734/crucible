import Foundation

/// A length or angle in a recipe: a plain number, or a formula over named parameters ("wall * 2 + 1").
/// Lengths are millimetres, angles degrees.
public enum CADValue: Equatable, Sendable, Codable, ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByStringLiteral
{
    case number(Double)
    case formula(String)

    public init(floatLiteral value: Double) { self = .number(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(stringLiteral value: String) { self = .formula(value) }

    public init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if let number = try? single.decode(Double.self) { self = .number(number) } else { self = .formula(try single.decode(String.self)) }
    }

    /// With a resolver in `userInfo` (see `CADResolver.userInfoKey`) a formula is written as its number.
    public func encode(to encoder: Encoder) throws {
        var single = encoder.singleValueContainer()
        switch self {
        case .number(let number): try single.encode(number)
        case .formula(let text):
            if let resolver = encoder.userInfo[CADResolver.userInfoKey] as? CADResolver {
                try single.encode(try resolver.evaluate(text))
            } else {
                try single.encode(text)
            }
        }
    }
}

/// Evaluates formulas against the recipe's named parameters.
public struct CADResolver: Sendable {
    public static let userInfoKey = CodingUserInfoKey(rawValue: "crucible.cad.resolver")!

    public let values: [String: Double]

    /// Parameters may use each other in any order; a loop is an error.
    public init(parameters: [String: CADValue]) throws {
        var done: [String: Double] = [:]
        func resolve(_ name: String, path: [String]) throws -> Double {
            if let known = done[name] { return known }
            guard let value = parameters[name] else { throw CADError.failed("unknown parameter \(name)") }
            if path.contains(name) { throw CADError.failed("parameters loop: \((path + [name]).joined(separator: " > "))") }
            let number: Double
            switch value {
            case .number(let plain): number = plain
            case .formula(let text):
                var parser = FormulaParser(text: text) { try resolve($0, path: path + [name]) }
                number = try parser.parse()
            }
            done[name] = number
            return number
        }
        for name in parameters.keys.sorted() { _ = try resolve(name, path: []) }
        values = done
    }

    public func evaluate(_ text: String) throws -> Double {
        var parser = FormulaParser(text: text) { name in
            guard let value = values[name] else { throw CADError.failed("unknown parameter \(name) in \"\(text)\"") }
            return value
        }
        return try parser.parse()
    }
}

/// `+ - * /`, parentheses, unary minus, numbers and parameter names.
private struct FormulaParser {
    let characters: [Character]
    let lookup: (String) throws -> Double
    var index = 0
    let text: String

    init(text: String, lookup: @escaping (String) throws -> Double) {
        self.text = text
        characters = Array(text)
        self.lookup = lookup
    }

    mutating func parse() throws -> Double {
        let value = try sum()
        skipSpaces()
        if index < characters.count { throw CADError.failed("cannot read \"\(text)\" at \"\(characters[index])\"") }
        return value
    }

    private mutating func skipSpaces() { while index < characters.count, characters[index] == " " { index += 1 } }

    private mutating func accept(_ symbol: Character) -> Bool {
        skipSpaces()
        guard index < characters.count, characters[index] == symbol else { return false }
        index += 1
        return true
    }

    private mutating func sum() throws -> Double {
        var value = try product()
        while true {
            if accept("+") { value += try product() } else if accept("-") { value -= try product() } else { return value }
        }
    }

    private mutating func product() throws -> Double {
        var value = try unary()
        while true {
            if accept("*") { value *= try unary() } else if accept("/") {
                let divisor = try unary()
                if divisor == 0 { throw CADError.failed("division by zero in \"\(text)\"") }
                value /= divisor
            } else { return value }
        }
    }

    private mutating func unary() throws -> Double {
        if accept("-") { return -(try unary()) }
        if accept("(") {
            let value = try sum()
            if !accept(")") { throw CADError.failed("missing ) in \"\(text)\"") }
            return value
        }
        skipSpaces()
        let start = index
        if index < characters.count, characters[index].isNumber || characters[index] == "." {
            while index < characters.count, characters[index].isNumber || characters[index] == "." { index += 1 }
            guard let number = Double(String(characters[start..<index])) else { throw CADError.failed("bad number in \"\(text)\"") }
            return number
        }
        while index < characters.count, characters[index].isLetter || characters[index] == "_" || (index > start && characters[index].isNumber) {
            index += 1
        }
        if index == start { throw CADError.failed("expected a value in \"\(text)\"") }
        return try lookup(String(characters[start..<index]))
    }
}

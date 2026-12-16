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

extension CADValue {
    /// Half of it: the number halved, or the formula over two.
    public var halved: CADValue {
        switch self {
        case .number(let number): .number(number / 2)
        case .formula(let text): .formula("(\(text)) / 2")
        }
    }

    /// This and `other` added, as a number when both are numbers and as a formula when one is.
    public func plus(_ other: CADValue) -> CADValue { combined(with: other, "+", +) }

    /// `other` taken from this, as a number when both are numbers and as a formula when one is.
    public func minus(_ other: CADValue) -> CADValue { combined(with: other, "-", -) }

    private func combined(with other: CADValue, _ sign: String, _ plain: (Double, Double) -> Double) -> CADValue {
        if case .number(let a) = self, case .number(let b) = other { return .number(plain(a, b)) }
        func text(_ value: CADValue) -> String {
            switch value {
            case .number(let number): "\(number)"
            case .formula(let formula): formula
            }
        }
        return .formula("(\(text(self))) \(sign) (\(text(other)))")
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

/// `+ - * /` and `^` (a power, which binds tighter than a product and goes to the right: `2 ^ 3 ^ 2` is 2 ^ 9, and `-2 ^ 2` is
/// -(2 ^ 2)), parentheses, unary minus, numbers, parameter names, `pi` and these functions: `sin`, `cos` and `tan` of an angle in
/// degrees, `asin`, `acos`, `atan` and `atan2(y, x)` that give one, `sqrt`, `abs`, `round`, `floor` and `ceil`, and `min` and `max`
/// of any numbers. Angles are degrees here because every angle of a recipe is.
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
        guard value.isFinite else { throw CADError.failed("\"\(text)\" is not a number") }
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
        return try power()
    }

    /// A value, and a power of it when a `^` follows: the exponent is itself a power, so a row of them goes to the right.
    private mutating func power() throws -> Double {
        let base = try atom()
        guard accept("^") else { return base }
        let exponent = try unary()
        let result = pow(base, exponent)
        guard result.isFinite else { throw CADError.failed("\"\(text)\" is not a number: \(base) ^ \(exponent) has no value") }
        return result
    }

    private mutating func atom() throws -> Double {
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
        let name = String(characters[start..<index])
        if accept("(") { return try call(name) }
        // A part's own `pi` is the one used; without one, the number.
        do { return try lookup(name) } catch where name == "pi" { return Double.pi }
    }

    private static let functions = ["sin", "cos", "tan", "asin", "acos", "atan", "atan2", "sqrt", "abs", "min", "max", "round", "floor", "ceil"]

    /// The function `name` of the arguments that follow the "(" just read, up to the ")".
    private mutating func call(_ name: String) throws -> Double {
        guard Self.functions.contains(name) else {
            throw CADError.failed("unknown function \(name) in \"\(text)\"; the functions are \(Self.functions.joined(separator: ", "))")
        }
        var arguments: [Double] = []
        if !accept(")") {
            repeat { arguments.append(try sum()) } while accept(",")
            if !accept(")") { throw CADError.failed("missing ) in \"\(text)\"") }
        }
        func wrong(_ wanted: String) -> CADError { .failed("\(name) takes \(wanted), not \(arguments.count), in \"\(text)\"") }
        switch name {
        case "atan2": guard arguments.count == 2 else { throw wrong("2 numbers") }
        case "min", "max": guard !arguments.isEmpty else { throw wrong("at least 1 number") }
        default: guard arguments.count == 1 else { throw wrong("1 number") }
        }
        let first = arguments[0]
        let result: Double
        switch name {
        case "sin": result = Self.sine(degrees: first)
        case "cos": result = Self.sine(degrees: first + 90)
        case "tan": result = Self.sine(degrees: first) / Self.sine(degrees: first + 90)
        case "asin": result = asin(first) * 180 / .pi
        case "acos": result = acos(first) * 180 / .pi
        case "atan": result = atan(first) * 180 / .pi
        case "atan2": result = atan2(first, arguments[1]) * 180 / .pi
        case "sqrt": result = first.squareRoot()
        case "abs": result = abs(first)
        case "round": result = first.rounded()
        case "floor": result = first.rounded(.down)
        case "ceil": result = first.rounded(.up)
        case "min": result = arguments.min() ?? first
        default: result = arguments.max() ?? first
        }
        guard result.isFinite else {
            let given = arguments.map { "\($0)" }.joined(separator: ", ")
            throw CADError.failed("\"\(text)\" is not a number: \(name) of \(given) has no value")
        }
        return result
    }

    /// The sine of an angle in degrees; exact at the quarter turns, where the radian way leaves 1.2e-16 for sin(180).
    private static func sine(degrees: Double) -> Double {
        switch degrees.truncatingRemainder(dividingBy: 360) {
        case 0, 180, -180: return 0
        case 90, -270: return 1
        case 270, -90: return -1
        case let turn: return sin(turn * .pi / 180)
        }
    }
}

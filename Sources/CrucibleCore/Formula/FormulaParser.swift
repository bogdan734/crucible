import Foundation

/// Recursive descent over a formula: sums, products, powers, unary minus, calls, numbers with units and names.
struct FormulaParser {
    private let chars: [Character]
    private var i = 0

    init(_ text: String) { chars = Array(text) }

    mutating func parse() throws(FormulaError) -> FormulaNode {
        let node = try sum()
        skipSpaces()
        guard i == chars.count else { throw .syntax("an operator before «\(rest)»") }
        return node
    }

    private mutating func sum() throws(FormulaError) -> FormulaNode {
        var node = try product()
        while true {
            skipSpaces()
            guard let c = peek, "+-−".contains(c) else { return node }
            i += 1
            node = .binary(c == "+" ? .add : .subtract, node, try product())
        }
    }

    private mutating func product() throws(FormulaError) -> FormulaNode {
        var node = try unary()
        while true {
            skipSpaces()
            guard let c = peek, "*/×·÷".contains(c) else { return node }
            i += 1
            node = .binary(c == "/" || c == "÷" ? .divide : .multiply, node, try unary())
        }
    }

    /// Unary minus binds looser than a power: `-2^2` is −4.
    private mutating func unary() throws(FormulaError) -> FormulaNode {
        skipSpaces()
        if let c = peek, "+-−".contains(c) {
            i += 1
            let operand = try unary()
            return c == "+" ? operand : .negate(operand)
        }
        return try power()
    }

    private mutating func power() throws(FormulaError) -> FormulaNode {
        let base = try primary()
        skipSpaces()
        guard peek == "^" else { return base }
        i += 1
        return .binary(.power, base, try unary())
    }

    private mutating func primary() throws(FormulaError) -> FormulaNode {
        skipSpaces()
        guard let c = peek else { throw .syntax("a number or a name at the end") }
        if c == "(" {
            i += 1
            let inner = try sum()
            try expect(")")
            return inner
        }
        if c.isASCII, c.isNumber { return try numberWithUnit() }
        guard c.isLetter || c == "_" else { throw .syntax("a number or a name at «\(rest)»") }
        let name = scanName()
        skipSpaces()
        guard peek == "(" else { return .name(name) }
        i += 1
        var arguments: [FormulaNode] = []
        skipSpaces()
        if peek != ")" {
            arguments.append(try sum())
            while separator() { arguments.append(try sum()) }
        }
        try expect(")")
        return .call(name, arguments)
    }

    private mutating func numberWithUnit() throws(FormulaError) -> FormulaNode {
        let start = i
        skipDigits()
        if let c = peek, c == "." || c == ",", let d = next, d.isASCII, d.isNumber {
            i += 1
            skipDigits()
        }
        if let c = peek, c == "e" || c == "E" {
            var j = i + 1
            if j < chars.count, "+-".contains(chars[j]) { j += 1 }
            if j < chars.count, chars[j].isASCII, chars[j].isNumber {
                i = j
                skipDigits()
            }
        }
        let literal = String(chars[start..<i]).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(literal) else { throw .syntax("a number at «\(literal)»") }
        let afterNumber = i
        skipSpaces()
        if let unit = scanUnit() {
            return .literal(Quantity(si: unit.toSI(value), dimension: unit.dimension))
        }
        i = afterNumber
        return .literal(Quantity(si: value, dimension: .dimensionless))
    }

    /// The longest unit spelling at the cursor that ends where a name would end.
    private mutating func scanUnit() -> UnitDefinition? {
        for (spelling, definition) in UnitCatalog.spellings {
            let end = i + spelling.count
            guard end <= chars.count, String(chars[i..<end]) == spelling else { continue }
            if end < chars.count, !Self.endsToken(chars[end]) { continue }
            i = end
            return definition
        }
        return nil
    }

    private mutating func scanName() -> String {
        let start = i
        i += 1
        while let c = peek {
            if c.isLetter || c.isNumber || c == "_" {
                i += 1
            } else if c == ".", let d = next, d.isLetter || d == "_" {
                i += 1
            } else {
                break
            }
        }
        return String(chars[start..<i])
    }

    /// `;` or a comma; a comma between digits was already taken by the number.
    private mutating func separator() -> Bool {
        skipSpaces()
        guard let c = peek, c == ";" || c == "," else { return false }
        i += 1
        return true
    }

    private mutating func expect(_ wanted: Character) throws(FormulaError) {
        skipSpaces()
        guard peek == wanted else { throw .syntax("«\(wanted)» at «\(rest)»") }
        i += 1
    }

    private mutating func skipSpaces() {
        while let c = peek, c.isWhitespace { i += 1 }
    }

    private mutating func skipDigits() {
        while let c = peek, c.isASCII, c.isNumber { i += 1 }
    }

    private var peek: Character? { i < chars.count ? chars[i] : nil }
    private var next: Character? { i + 1 < chars.count ? chars[i + 1] : nil }
    private var rest: String { i < chars.count ? String(chars[i...]) : "the end" }

    private static func endsToken(_ c: Character) -> Bool { c.isWhitespace || "+-−*/×·÷^();,".contains(c) }
}

indirect enum FormulaNode: Sendable {
    enum Operator: Sendable { case add, subtract, multiply, divide, power }

    case literal(Quantity)
    case name(String)
    case negate(FormulaNode)
    case binary(Operator, FormulaNode, FormulaNode)
    case call(String, [FormulaNode])

    static let constants: [String: Double] = ["pi": .pi, "π": .pi]

    var names: [String] {
        switch self {
        case .literal: []
        case .name(let name): Self.constants[name] == nil ? [name] : []
        case .negate(let operand): operand.names
        case .binary(_, let l, let r): l.names + r.names
        case .call(_, let arguments): arguments.flatMap(\.names)
        }
    }

    func evaluate(_ scope: (String) throws(FormulaError) -> Quantity) throws(FormulaError) -> Quantity {
        let result: Quantity
        switch self {
        case .literal(let quantity):
            result = quantity
        case .name(let name):
            if let constant = Self.constants[name] {
                result = Quantity(si: constant, dimension: .dimensionless)
            } else {
                result = try scope(name)
            }
        case .negate(let operand):
            let value = try operand.evaluate(scope)
            result = Quantity(si: -value.si, dimension: value.dimension)
        case let .binary(op, l, r):
            result = try Self.apply(op, try l.evaluate(scope), try r.evaluate(scope))
        case let .call(name, arguments):
            var values: [Quantity] = []
            for argument in arguments { values.append(try argument.evaluate(scope)) }
            result = try Self.call(name, values)
        }
        guard result.si.isFinite else { throw .notFinite }
        return result
    }

    private static func apply(_ op: Operator, _ a: Quantity, _ b: Quantity) throws(FormulaError) -> Quantity {
        switch op {
        case .add, .subtract:
            guard a.dimension == b.dimension else { throw .dimensionMismatch(expected: a.dimension, got: b.dimension) }
            return Quantity(si: op == .add ? a.si + b.si : a.si - b.si, dimension: a.dimension)
        case .multiply:
            return Quantity(si: a.si * b.si, dimension: a.dimension * b.dimension)
        case .divide:
            return Quantity(si: a.si / b.si, dimension: a.dimension / b.dimension)
        case .power:
            let exponent = try plain(b)
            if a.dimension == .dimensionless { return Quantity(si: pow(a.si, exponent), dimension: .dimensionless) }
            // A dimension can only be raised to a whole power.
            let whole = exponent.rounded()
            guard abs(exponent - whole) < 1e-9, let dimension = a.dimension.raised(to: Int(whole)) else {
                throw .dimensionMismatch(expected: .dimensionless, got: a.dimension)
            }
            return Quantity(si: pow(a.si, whole), dimension: dimension)
        }
    }

    private static func call(_ name: String, _ arguments: [Quantity]) throws(FormulaError) -> Quantity {
        func single() throws(FormulaError) -> Quantity {
            guard arguments.count == 1 else { throw .syntax("one argument for \(name)") }
            return arguments[0]
        }
        func scalar(_ value: Double) -> Quantity { Quantity(si: value, dimension: .dimensionless) }
        switch name {
        case "sin": return scalar(sin(try plain(single())))
        case "cos": return scalar(cos(try plain(single())))
        case "tan": return scalar(tan(try plain(single())))
        case "asin": return scalar(asin(try plain(single())))
        case "acos": return scalar(acos(try plain(single())))
        case "atan": return scalar(atan(try plain(single())))
        case "abs":
            let value = try single()
            return Quantity(si: abs(value.si), dimension: value.dimension)
        case "sqrt":
            let value = try single()
            guard let dimension = value.dimension.halved() else {
                throw .dimensionMismatch(expected: .dimensionless, got: value.dimension)
            }
            return Quantity(si: value.si.squareRoot(), dimension: dimension)
        case "min", "max":
            guard let first = arguments.first else { throw .syntax("an argument for \(name)") }
            for value in arguments where value.dimension != first.dimension {
                throw .dimensionMismatch(expected: first.dimension, got: value.dimension)
            }
            let numbers = arguments.map(\.si)
            return Quantity(si: name == "min" ? numbers.min()! : numbers.max()!, dimension: first.dimension)
        default:
            throw .unknownFunction(name)
        }
    }

    private static func plain(_ value: Quantity) throws(FormulaError) -> Double {
        guard value.dimension == .dimensionless else {
            throw .dimensionMismatch(expected: .dimensionless, got: value.dimension)
        }
        return value.si
    }
}

extension Dimension {
    fileprivate var exponents: [Int8] { [m, kg, s, a, k, mol, cd] }

    fileprivate init(exponents e: [Int8]) {
        self.init(m: e[0], kg: e[1], s: e[2], a: e[3], k: e[4], mol: e[5], cd: e[6])
    }

    fileprivate func raised(to power: Int) -> Dimension? {
        var result: [Int8] = []
        for e in exponents {
            let (value, overflow) = e.multipliedReportingOverflow(by: Int8(clamping: power))
            guard !overflow, abs(power) <= Int(Int8.max) else { return nil }
            result.append(value)
        }
        return Dimension(exponents: result)
    }

    fileprivate func halved() -> Dimension? {
        guard exponents.allSatisfy({ $0 % 2 == 0 }) else { return nil }
        return Dimension(exponents: exponents.map { $0 / 2 })
    }
}

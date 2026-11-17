import Foundation
import Testing

@testable import CrucibleCore

@Suite struct SchemaTests {
    @Test func duplicateKindThrows() throws {
        var registry = ComponentRegistry()
        try registry.register(Fixtures.component("a"))
        #expect(throws: SchemaError.duplicateKind("a")) { try registry.register(Fixtures.component("a")) }
    }

    @Test func defaultOutsideHardThrows() {
        var registry = ComponentRegistry()
        let spec = Fixtures.component(parameters: [Fixtures.number("p", hard: 0...10, typical: 1...5, value: 11)])
        #expect(throws: SchemaError.defaultOutsideHard(kind: "part", key: "p")) { try registry.register(spec) }
    }

    @Test func typicalOutsideHardThrows() {
        var registry = ComponentRegistry()
        let spec = Fixtures.component(parameters: [Fixtures.number("p", hard: 0...10, typical: 5...20, value: 5)])
        #expect(throws: SchemaError.typicalOutsideHard(kind: "part", key: "p")) { try registry.register(spec) }
    }

    @Test func choiceDefaultMustBeOption() {
        var registry = ComponentRegistry()
        let fuel = ParameterSpec(
            key: "fuel", domain: .choice([ChoiceOption(id: "diesel", names: [:])]),
            defaultValue: .choice("coal"), names: [:])
        #expect(throws: SchemaError.choiceDefaultMustBeOption(kind: "part", key: "fuel")) {
            try registry.register(Fixtures.component(parameters: [fuel]))
        }
    }

    @Test func defaultOfWrongTypeThrows() {
        var registry = ComponentRegistry()
        let turbo = ParameterSpec(key: "turbo", domain: .flag, defaultValue: .integer(1), names: [:])
        #expect(throws: SchemaError.defaultTypeMismatch(kind: "part", key: "turbo")) {
            try registry.register(Fixtures.component(parameters: [turbo]))
        }
    }

    @Test func unknownDisplayUnitThrows() {
        var registry = ComponentRegistry()
        let spec = Fixtures.component(parameters: [Fixtures.number("p", display: "furlong")])
        #expect(throws: SchemaError.unknownDisplayUnit(kind: "part", key: "p")) { try registry.register(spec) }
    }

    @Test func displayUnitMustMatchDimension() {
        var registry = ComponentRegistry()
        let spec = Fixtures.component(parameters: [Fixtures.number("p", dimension: .pressure, display: "mm")])
        #expect(throws: SchemaError.displayUnitDimensionMismatch(kind: "part", key: "p")) {
            try registry.register(spec)
        }
    }

    @Test func duplicateParameterAndPortThrow() {
        var registry = ComponentRegistry()
        let twice = Fixtures.component(parameters: [Fixtures.number("p"), Fixtures.number("p")])
        #expect(throws: SchemaError.duplicateParameter(kind: "part", key: "p")) { try registry.register(twice) }
        let ports = Fixtures.component(ports: [PortSpec(name: "a", kind: .shaft), PortSpec(name: "a", kind: .fluid)])
        #expect(throws: SchemaError.duplicatePort(kind: "part", name: "a")) { try registry.register(ports) }
    }

    @Test func registryReturnsSpecsSortedByKind() {
        let registry = Fixtures.registry
        #expect(registry.spec("engine")?.parameters.count == 5)
        #expect(registry.spec("nope") == nil)
        #expect(registry.all.map(\.kind) == ["engine", "gearbox", "plenum", "rotary"])
    }
}

@Suite struct ParamDomainTests {
    private let pressure = ParamDomain.number(
        dimension: .pressure, display: "bar", hard: 0...10, typical: 2...5)

    @Test func numberChecksHardThenTypical() {
        #expect(pressure.check(.number(3)) == .ok)
        #expect(pressure.check(.number(7)) == .outsideTypical(typical: 2...5))
        #expect(pressure.check(.number(11)) == .outOfRange(allowed: 0...10))
        #expect(pressure.check(.number(.nan)) == .outOfRange(allowed: 0...10))
    }

    @Test func choiceResolvesByIdOrAnyName() {
        let fuel = Fixtures.engine.parameter("fuel")!.domain
        #expect(fuel.choiceID(for: "Бензин") == "gasoline")
        #expect(fuel.choiceID(for: "бензін") == "gasoline")
        #expect(fuel.choiceID(for: "PETROL") == "gasoline")
        #expect(fuel.choiceID(for: "diesel") == "diesel")
        #expect(fuel.choiceID(for: "керосин") == nil)
        #expect(fuel.choiceID(for: "  ") == nil)
        #expect(ParamDomain.flag.choiceID(for: "x") == nil)
    }

    @Test func integerChoiceAndFlag() {
        #expect(ParamDomain.integer(1...4).check(.integer(5)) == .outOfIntegerRange(allowed: 1...4))
        let choice = ParamDomain.choice([ChoiceOption(id: "a", names: [:]), ChoiceOption(id: "b", names: [:])])
        #expect(choice.check(.choice("c")) == .unknownChoice(options: ["a", "b"]))
        #expect(ParamDomain.flag.check(.flag(true)) == .ok)
        #expect(ParamDomain.flag.check(.number(1)) == .typeMismatch)
    }

    @Test func valueFromTypedText() throws {
        let bore = Fixtures.engine.parameter("bore")!.domain
        func metres(_ text: String) throws -> Double {
            guard case .number(let value) = try bore.value(from: text) else { return .nan }
            return value
        }
        let (millimetres, centimetres) = (try metres("86"), try metres("8.6 cm"))
        #expect(abs(millimetres - 0.086) < 1e-12 && abs(centimetres - 0.086) < 1e-12)
        #expect(throws: InputError.unit(.dimensionMismatch(expected: .length, got: .mass))) { try bore.value(from: "86 kg") }
        #expect(try ParamDomain.integer(1...16).value(from: " 6 ") == .integer(6))
        #expect(throws: InputError.notAnInteger("6.5")) { try ParamDomain.integer(1...16).value(from: "6.5") }
        let fuel = Fixtures.engine.parameter("fuel")!.domain
        #expect(try fuel.value(from: "petrol") == .choice("gasoline"))
        #expect(throws: InputError.unknownChoice("kerosene")) { try fuel.value(from: "kerosene") }
        #expect(try ParamDomain.flag.value(from: "Вкл") == .flag(true))
        #expect(try ParamDomain.flag.value(from: "off") == .flag(false))
        #expect(throws: InputError.notAFlag("maybe")) { try ParamDomain.flag.value(from: "maybe") }
        #expect(throws: InputError.notTyped) { try ParamDomain.text.value(from: "x") }
        // Words a person types are kept as typed, less the spaces round them; they hold words and nothing else.
        #expect(try ParamDomain.words.value(from: " CC(C)CO ") == .text("CC(C)CO"))
        #expect(ParamDomain.words.check(.text("")) == .ok && ParamDomain.words.check(.number(1)) == .typeMismatch)
    }
}

@Suite struct ParamValueTests {
    @Test func roundTripKeepsKindOfWholeNumbers() throws {
        let values: [ParamValue] = [.number(2), .number(2.5), .integer(2), .choice("diesel"), .flag(true)]
        let data = try JSONEncoder().encode(values)
        #expect(try JSONDecoder().decode([ParamValue].self, from: data) == values)
    }

    @Test func emptyObjectIsRejected() {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ParamValue.self, from: Data("{}".utf8)) }
    }
}

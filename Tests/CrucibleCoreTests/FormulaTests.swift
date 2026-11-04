import Foundation
import Testing

@testable import CrucibleCore

@Suite struct FormulaTests {
    private func value(_ text: String, _ names: [String: Quantity] = [:]) throws -> Quantity {
        try Formula(text).evaluate { (name: String) throws(FormulaError) -> Quantity in
            guard let quantity = names[name] else { throw .unknownName(name) }
            return quantity
        }
    }

    @Test func unitsAndPrecedence() throws {
        let result = try value("2 * 0,5 м + 10 см")
        #expect(result.dimension == .length)
        #expect(abs(result.si - 1.1) < 1e-12)
        #expect(try value("2 + 3 * 4").si == 14)
        #expect(try value("(2 + 3) * 4").si == 20)
        #expect(try value("-2^2").si == -4)
        #expect(try value("30 km/h").si == 30 / 3.6)
    }

    @Test func degreesAreRadians() throws {
        #expect(abs(try value("sin(30 deg)").si - 0.5) < 1e-12)
        #expect(abs(try value("90°").si - Double.pi / 2) < 1e-12)
        #expect(abs(try value("pi / 2").si - Double.pi / 2) < 1e-12)
        #expect(abs(try value("12 %").si - 0.12) < 1e-12)
    }

    @Test func dimensionMismatchThrows() {
        #expect(throws: FormulaError.dimensionMismatch(expected: .length, got: .time)) { try value("1 m + 1 s") }
        #expect(throws: FormulaError.dimensionMismatch(expected: .dimensionless, got: .length)) { try value("sin(2 m)") }
    }

    @Test func unknownNameThrows() {
        #expect(throws: FormulaError.unknownName("chord")) { try value("chord * 2") }
        #expect(throws: FormulaError.unknownFunction("log")) { try value("log(2)") }
    }

    @Test func namesFromScope() throws {
        let chord = Quantity(si: 0.5, dimension: .length)
        let result = try value("chord * 0,12 + wing1.offset", ["chord": chord, "wing1.offset": chord])
        #expect(abs(result.si - 0.56) < 1e-12)
        #expect(try Formula("a + b.c * a").names() == ["a", "b.c", "a"])
    }

    @Test func powersAndRoots() throws {
        let root = try value("sqrt(4 m2)")
        #expect(root.dimension == .length && root.si == 2)
        let square = try value("(2 m)^2")
        #expect(square.dimension == .area && square.si == 4)
        #expect(abs(try value("2^0,5").si - 2.0.squareRoot()) < 1e-12)
        #expect(throws: FormulaError.dimensionMismatch(expected: .dimensionless, got: .length)) { try value("(2 m)^0,5") }
        #expect(throws: FormulaError.dimensionMismatch(expected: .dimensionless, got: .length)) { try value("sqrt(2 m)") }
    }

    @Test func argumentsAndDecimalCommas() throws {
        #expect(try value("max(1,5; 2)").si == 2)
        #expect(try value("min(1, 5)").si == 1)
        #expect(try value("min(1,5)").si == 1.5)
        #expect(try value("max(1 cm; 2 mm)").si == 0.01)
        #expect(throws: FormulaError.dimensionMismatch(expected: .length, got: .time)) { try value("max(1 m; 2 s)") }
    }

    @Test func badTextThrows() {
        #expect(throws: FormulaError.syntax(at: "")) { try value("2 *") }
        #expect(throws: FormulaError.syntax(at: "")) { try value("(1 + 2") }
        #expect(throws: FormulaError.syntax(at: "chord")) { try value("2 chord") }
        #expect(throws: FormulaError.arguments("sin")) { try value("sin(1; 2)") }
        #expect(throws: FormulaError.notFinite) { try value("1 / 0") }
    }

    @Test func roundTripsAsText() throws {
        let data = try JSONEncoder().encode(Formula("chord * 0.12"))
        #expect(String(data: data, encoding: .utf8) == "\"chord * 0.12\"")
        #expect(try JSONDecoder().decode(Formula.self, from: data) == Formula("chord * 0.12"))
    }
}

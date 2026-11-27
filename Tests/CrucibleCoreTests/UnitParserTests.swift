import Testing

@testable import CrucibleCore

@Suite struct UnitParserTests {
    private func si(_ text: String, _ dimension: Dimension, default unit: UnitSymbol? = nil) throws -> Double {
        try UnitParser.parse(text, expecting: dimension, defaultUnit: unit).si
    }

    @Test func barToPascal() throws {
        #expect(try si("2 бар", .pressure) == 200_000)
    }

    @Test func metricHorsepower() throws {
        #expect(abs(try si("300 л.с.", .power) - 220_649.625) < 0.01)
    }

    @Test func mechanicalHorsepower() throws {
        #expect(abs(try si("300 hp", .power) - 223_710.0) < 1.0)
    }

    @Test func commaDecimal() throws {
        #expect(abs(try si("5,5 мм", .length) - 0.0055) < 1e-12)
    }

    @Test func massFlow() throws {
        let (perSecond, perHour, grams) = (try si("0,2 кг/с", .massFlow), try si("720 кг/ч", .massFlow), try si("150 g/s", .massFlow))
        #expect(abs(perSecond - 0.2) < 1e-12 && abs(perHour - 0.2) < 1e-12 && abs(grams - 0.15) < 1e-12)
    }

    @Test func flowsAndConductances() throws {
        let (pump, litres, radiator) = (try si("1,5 л/с", .volumeFlow), try si("90 л/мин", .volumeFlow), try si("1,2 кВт/К", .thermalConductance))
        #expect(abs(pump - 1.5e-3) < 1e-15 && abs(litres - 1.5e-3) < 1e-15 && abs(radiator - 1200) < 1e-9)
    }

    @Test func celsius() throws {
        #expect(abs(try si("95 °C", .temperature) - 368.15) < 1e-9)
    }

    @Test func rpm() throws {
        #expect(abs(try si("3000 об/мин", .angularVelocity) - 314.159_265) < 1e-5)
    }

    @Test func accelerationAndHertz() throws {
        // A swing a second is a turn a second: 2π rad/s.
        let (braking, plain, cycles) = (try si("3,5 м/с²", .acceleration), try si("3.5 m/s2", .acceleration), try si("2 Гц", .angularVelocity))
        #expect(abs(braking - 3.5) < 1e-12 && abs(plain - 3.5) < 1e-12 && abs(cycles - 4 * .pi) < 1e-12)
    }

    @Test func airByTheHourAndByTheMinute() throws {
        // A fan's passport: cubic metres an hour, or cubic feet a minute, a foot being 0.3048 m.
        let (hourly, plain, feet) = (try si("108 м³/ч", .volumeFlow), try si("60 m3/h", .volumeFlow), try si("50 cfm", .volumeFlow))
        #expect(abs(hourly - 0.03) < 1e-12 && abs(plain - 1.0 / 60) < 1e-12 && abs(feet - 50 * 0.3048 * 0.3048 * 0.3048 / 60) < 1e-12)
    }

    @Test func bareNumberUsesDefaultUnit() throws {
        #expect(try si("1,2", .pressure, default: "bar") == 120_000)
    }

    @Test func mismatchThrows() {
        #expect(throws: UnitError.dimensionMismatch(expected: .length, got: .power)) {
            try UnitParser.parse("300 л.с.", expecting: .length, defaultUnit: nil)
        }
    }

    @Test func emptyAndGarbageThrow() {
        #expect(throws: UnitError.empty) {
            try UnitParser.parse("  ", expecting: .length, defaultUnit: nil)
        }
        #expect(throws: UnitError.invalidNumber("бар")) {
            try UnitParser.parse("бар", expecting: .pressure, defaultUnit: nil)
        }
        #expect(throws: UnitError.unknownUnit("парсек")) {
            try UnitParser.parse("5 парсек", expecting: .length, defaultUnit: nil)
        }
        #expect(throws: UnitError.missingUnit(expected: .length)) {
            try UnitParser.parse("5", expecting: .length, defaultUnit: nil)
        }
    }
}

@Suite struct UnitFormatterTests {
    @Test func dropsTrailingZerosAndLocalizesLabel() {
        let kmh = Quantity(si: 30, dimension: .velocity)
        #expect(UnitFormatter(lang: .ru).string(kmh, in: "km/h", digits: 4) == "108 км/ч")
        let boost = Quantity(si: 120_000, dimension: .pressure)
        #expect(UnitFormatter(lang: .ru).string(boost, in: "bar", digits: 4) == "1,2 бар")
        #expect(UnitFormatter(lang: .en).string(boost, in: "bar", digits: 4) == "1.2 bar")
    }

    @Test func valueAndLabelCanBeAskedSeparately() {
        let speed = Quantity(si: 30, dimension: .velocity)
        let formatter = UnitFormatter(lang: .uk)
        #expect(formatter.value(speed, in: "km/h", digits: 4) == "108")
        #expect(formatter.label(for: "km/h") == "км/год")
        #expect(formatter.label(for: "1") == "")
    }

    @Test func dimensionlessHasNoLabel() {
        let ratio = Quantity(si: 10.5, dimension: .dimensionless)
        #expect(UnitFormatter(lang: .ru).string(ratio, in: "1", digits: 4) == "10,5")
    }

    @Test func convertsOffsetUnits() {
        let t = Quantity(si: 368.15, dimension: .temperature)
        #expect(UnitFormatter(lang: .en).string(t, in: "degC", digits: 4) == "95 °C")
    }
}

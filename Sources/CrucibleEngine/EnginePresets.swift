import CrucibleCore
import Foundation

/// An engine to start from: the numbers of a well-known one of its class, what its maker says it gives, and where each number comes
/// from. A number that could not be found is an estimate and says so.
public struct EnginePreset: Sendable, Identifiable {
    /// What the maker states: peak torque, N·m, at rpm, and peak power, W, at rpm. A turbocharged engine holds its torque on a plateau
    /// from `plateauFrom` to `torqueSpeed` and its power up to `powerSpeed`.
    public struct Passport: Sendable {
        public let torque: Double
        public let torqueSpeed: Double
        public let power: Double
        public let powerSpeed: Double
        public var plateauFrom: Double?
    }

    public let id: String
    public let title: String
    /// The engine's values where they differ from the kind's defaults, SI.
    public let values: [ParamKey: ParamValue]
    public let passport: Passport
    public let source: String

    /// The preset as a component of the model.
    public func component(id: ComponentID, parent: ComponentID?) -> Component {
        Component(id: id, kind: EngineKinds.engine.kind, name: title, parent: parent, values: values)
    }
}

public enum EnginePresets {
    private static func millimetres(_ value: Double) -> ParamValue { .number(value / 1000) }
    private static func degrees(_ value: Double) -> ParamValue { .number(value * .pi / 180) }
    private static func rpm(_ value: Double) -> ParamValue { .number(value * .pi / 30) }

    /// Rod lengths, valve sizes and lifts nobody publishes are estimated from the bore and stroke: a rod of 1.65 strokes, inlet valves
    /// of 0.40 bores and exhaust valves of 0.34 bores in a four-valve head, lifts of 0.28 of the valve.
    private static let estimate = "rod, valves and lifts not found are estimated (rod 1.65 strokes; four-valve head: inlet 0.40, exhaust 0.34 bore; lift 0.28 valve)"

    public static let all: [EnginePreset] = [
        EnginePreset(
            id: "i4-1.8", title: "Рядная четвёрка 1,8 л (класс Toyota 2ZR-FE)",
            values: [
                "bore": millimetres(80.5), "stroke": millimetres(88.3), "rod": millimetres(145.7), "compressionRatio": .number(10.0),
                "intakeValve": millimetres(32.2), "exhaustValve": millimetres(27.4), "intakeLift": millimetres(9.0), "exhaustLift": millimetres(7.7),
                "redline": rpm(6500),
            ],
            passport: .init(torque: 174, torqueSpeed: 4400, power: 98e3, powerSpeed: 6000),
            source: "80.5 x 88.3 mm, 10.0 : 1, 98 kW at 6000 rpm (SAE net): Toyota's service manual as Wikipedia quotes it; 174 N·m at 4400 rpm "
                + "of the US Corolla, as remembered: не проверено; \(estimate)"),
        EnginePreset(
            id: "i6-3.0", title: "Рядная шестёрка 3,0 л (класс BMW N52B30)",
            values: [
                "bore": millimetres(85), "stroke": millimetres(88), "rod": millimetres(145.2), "compressionRatio": .number(10.7), "cylinders": .integer(6),
                "intakeValve": millimetres(34.2), "exhaustValve": millimetres(29), "intakeLift": millimetres(9.9), "exhaustLift": millimetres(9.7),
                "redline": rpm(7000),
            ],
            passport: .init(torque: 300, torqueSpeed: 3250, power: 190e3, powerSpeed: 6600),
            source: "85 x 88 mm, 10.7 : 1, valves 34.2 and 29 mm, 190 kW at 6600 rpm and 300 N·m from 2500 to 4000 rpm (N52B30O0): "
                + "Wikipedia and bimmerarchive.org; lifts as remembered of Valvetronic: не проверено; \(estimate)"),
        EnginePreset(
            id: "v6-3.5", title: "V6 3,5 л (класс Toyota 2GR-FE)",
            values: [
                "bore": millimetres(94), "stroke": millimetres(83), "rod": millimetres(137), "compressionRatio": .number(10.8), "cylinders": .integer(6),
                "layout": .choice("vee"), "bankAngle": degrees(60), "intakeValve": millimetres(37.6), "exhaustValve": millimetres(32),
                "intakeLift": millimetres(10.5), "exhaustLift": millimetres(9.0), "redline": rpm(6800),
            ],
            passport: .init(torque: 337, torqueSpeed: 4700, power: 201e3, powerSpeed: 6200),
            source: "94 x 83 mm, 10.8 : 1, 201 kW at 6200 rpm, 337 N·m at 4700 rpm (Kluger): australiancar.reviews and Wikipedia; \(estimate)"),
        EnginePreset(
            id: "i4-2.0-rev", title: "Рядная четвёрка 2,0 л, высокооборотная (класс Honda K20A2)",
            values: [
                "bore": millimetres(86), "stroke": millimetres(86), "rod": millimetres(139), "compressionRatio": .number(11.0), "intakeValve": millimetres(35),
                "exhaustValve": millimetres(30), "intakeLift": millimetres(9.8), "exhaustLift": millimetres(8.4), "redline": rpm(8000),
            ],
            passport: .init(torque: 193, torqueSpeed: 5900, power: 149e3, powerSpeed: 7400),
            source: "86 x 86 mm, 11.0 : 1, 200 hp at 7400 rpm, 142 lb-ft at 5900 rpm: Wikipedia and 8020automotive.com; rod 139 mm and valves 35 and 30 mm "
                + "as remembered: не проверено; lifts estimated"),
        EnginePreset(
            id: "v8-6.2", title: "V8 6,2 л, два клапана (класс GM LS3)",
            values: [
                "bore": millimetres(103.25), "stroke": millimetres(92), "rod": millimetres(154.9), "compressionRatio": .number(10.7), "cylinders": .integer(8),
                "layout": .choice("vee"), "bankAngle": degrees(90), "cylinderSpacing": millimetres(111.8), "valvesPerCylinder": .integer(1),
                "intakeValve": millimetres(55.0), "exhaustValve": millimetres(40.4), "intakeLift": millimetres(14.0), "exhaustLift": millimetres(13.3),
                "reciprocatingMass": .number(0.8), "redline": rpm(6600),
            ],
            passport: .init(torque: 575, torqueSpeed: 4600, power: 321e3, powerSpeed: 5900),
            source: "103.25 x 92 mm, 10.7 : 1, valves 2.165 and 1.590 in, 430 hp at 5900 rpm, 424 lb-ft at 4600 rpm: GM via gmauthority.com and "
                + "chevrolet.com; rod 6.098 in, lifts 0.551 and 0.522 in, bore spacing 4.40 in as remembered: не проверено"),
        EnginePreset(
            id: "i4-2.0-di", title: "Рядная четвёрка 2,0 л, прямой впрыск, 13 : 1 (класс Mazda Skyactiv-G 2.0)",
            values: [
                "bore": millimetres(83.5), "stroke": millimetres(91.2), "rod": millimetres(150.5), "compressionRatio": .number(13.0), "delivery": .choice("direct"),
                "intakeValve": millimetres(33.4), "exhaustValve": millimetres(28.4), "intakeLift": millimetres(9.4), "exhaustLift": millimetres(8.0),
                "redline": rpm(6500),
            ],
            passport: .init(torque: 203, torqueSpeed: 4000, power: 116e3, powerSpeed: 6000),
            source: "83.5 x 91.2 mm, 13.0 : 1, direct injection: Mazda's owner's manual; 155 hp at 6000 rpm and 150 lb-ft at 4000 rpm of the US Mazda3 "
                + "as remembered: не проверено; \(estimate)"),
        EnginePreset(
            id: "i4-2.0-tsi", title: "Рядная четвёрка 2,0 л с турбонаддувом и прямым впрыском (класс VW EA888 Gen3)",
            values: [
                "bore": millimetres(82.5), "stroke": millimetres(92.8), "rod": millimetres(153.1), "compressionRatio": .number(9.6), "delivery": .choice("direct"),
                "intakeValve": millimetres(33.0), "exhaustValve": millimetres(28.05), "intakeLift": millimetres(9.24), "exhaustLift": millimetres(7.85),
                "knockK": .number(-1), "charger": .choice("turbo"), "boostPressure": .number(2.15e5), "turbineThroat": millimetres(19),
                "compressorChoke": .number(0.16), "redline": rpm(6500),
            ],
            passport: .init(torque: 350, torqueSpeed: 4400, power: 162e3, powerSpeed: 6200, plateauFrom: 1500),
            source: "82.5 x 92.8 mm, 9.6 : 1, 162 kW at 4500-6200 rpm and 350 N·m at 1500-4400 rpm (CHHB of the Golf 7 GTI): auto-data.net and "
                + "autohints.com; the real engine injects into the port as well and has a twin-scroll turbine; boost 2.15 bar, turbine throat 19 mm, "
                + "compressor choke 0.16 kg/s and octane index K = −1 fitted to this passport (K < 0 in boosted direct-injection engines: Kalghatgi); "
                + "\(estimate)"),
        EnginePreset(
            id: "i4-2.0-tdi", title: "Рядная четвёрка 2,0 л, турбодизель (класс VW EA288 2.0 TDI)",
            values: [
                "bore": millimetres(81), "stroke": millimetres(95.5), "rod": millimetres(157.6), "compressionRatio": .number(16.2), "ignition": .choice("compression"),
                "delivery": .choice("direct"), "fuel": .choice("diesel"), "lambda": .number(1.4), "injectionTiming": degrees(6),
                "intakeValve": millimetres(32.4), "exhaustValve": millimetres(27.54), "intakeLift": millimetres(9.07), "exhaustLift": millimetres(7.71),
                "pressureLimit": .number(180e5), "charger": .choice("turbo"), "boostPressure": .number(2.5e5), "turbineThroat": millimetres(16),
                "compressorChoke": .number(0.13), "redline": rpm(4800),
            ],
            passport: .init(torque: 340, torqueSpeed: 3000, power: 110e3, powerSpeed: 4000, plateauFrom: 1750),
            source: "81 x 95.5 mm, 16.2 : 1: fiches-auto.fr; 110 kW at 3500-4000 rpm and 340 N·m at 1750-3000 rpm (150 PS of the Golf 7): auto-data.net "
                + "and angurten.de; the real engine has a variable turbine, here a fixed one with a wastegate; boost 2.5 bar, turbine throat 16 mm, "
                + "compressor choke 0.13 kg/s, λ 1.4 and injection 6° before the top fitted to this passport; peak pressure limit 180 bar and "
                + "redline 4800 rpm: не проверено; \(estimate)"),
    ]
}

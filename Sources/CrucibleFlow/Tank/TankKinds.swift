import CrucibleCore
import Foundation

/// A tank of liquid as a component: its sizes, what is in it, how the liquid starts and how the tank moves.
public enum TankKinds {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// The liquids a tank can hold: the tunnel's media but air.
    static let liquids = TunnelMedium.all.filter { $0 != .air }

    public static let tank = ComponentSpec(
        kind: "tank",
        names: [.ru: "Бак с жидкостью", .uk: "Бак з рідиною", .en: "Tank of liquid"],
        parameters: [
            size("length", 1, 0.05...100, ru: ["длина бака", "длина"], uk: ["довжина бака", "довжина"], en: ["tank length", "length"], doc: "Внутренняя длина бака: вдоль неё бак тормозит и качается."),
            size("height", 0.6, 0.05...50, ru: ["высота бака", "высота"], uk: ["висота бака", "висота"], en: ["tank height", "height"], doc: "Внутренняя высота бака; сверху он открыт."),
            size("width", 0.5, 0.01...100, ru: ["ширина бака", "ширина"], uk: ["ширина бака", "ширина"], en: ["tank width", "width"], doc: "Размер поперёк: расчёт идёт в разрезе вдоль бака, силы и масса умножаются на ширину."),
            ParameterSpec(
                key: "liquid", domain: .choice(liquids.map(\.option)), defaultValue: .choice(TunnelMedium.water.id),
                names: [.ru: ["жидкость", "чем заполнен бак"], .uk: ["рідина"], .en: ["liquid", "fluid"]],
                doc: [.ru: "Что налито: вода, глицерин или моторное масло; плотность и вязкость — при температуре бака."], group: "Жидкость"),
            ParameterSpec(
                key: "temperature", domain: .number(dimension: .temperature, display: "degC", hard: 233.15...373.15, typical: 278.15...313.15),
                defaultValue: .number(293.15),
                names: [.ru: ["температура жидкости", "температура"], .uk: ["температура рідини", "температура"], .en: ["liquid temperature", "temperature"]],
                doc: [.ru: "От температуры зависят плотность и вязкость жидкости."], group: "Жидкость"),
            size("level", 0.3, 0...50, ru: ["уровень жидкости", "уровень", "глубина"], uk: ["рівень рідини", "рівень"], en: ["liquid level", "level", "depth"], doc: "Глубина жидкости в покое.", group: "Жидкость"),
            size("columnWidth", 0, 0...100, ru: ["ширина столба"], uk: ["ширина стовпа"], en: ["column width"], doc: "Столб жидкости у левой стенки, который отпускают в начале (как прорыв плотины); 0 — столба нет.", group: "Жидкость"),
            size("columnHeight", 0, 0...50, ru: ["высота столба"], uk: ["висота стовпа"], en: ["column height"], doc: "Высота столба над дном; он должен быть выше уровня.", group: "Жидкость"),
            ParameterSpec(
                key: "motion",
                domain: .choice([
                    ChoiceOption(id: "rest", names: [.ru: ["стоит", "покой"], .uk: ["стоїть"], .en: ["rest", "still"]]),
                    ChoiceOption(id: "brake", names: [.ru: ["тормозит", "торможение"], .uk: ["гальмує"], .en: ["brake", "braking"]]),
                    ChoiceOption(id: "shake", names: [.ru: ["качается", "тряска"], .uk: ["хитається"], .en: ["shake", "shaking"]]),
                ]),
                defaultValue: .choice("rest"),
                names: [.ru: ["движение бака", "движение"], .uk: ["рух бака", "рух"], .en: ["tank motion", "motion"]],
                doc: [.ru: "Бак стоит, тормозит с постоянным замедлением или качается вперёд-назад вдоль длины."], group: "Движение"),
            ParameterSpec(
                key: "deceleration", domain: .number(dimension: .acceleration, display: "m/s2", hard: 0...50, typical: 0.5...10), defaultValue: .number(3),
                names: [.ru: ["замедление", "торможение"], .uk: ["сповільнення"], .en: ["deceleration", "braking"]],
                doc: [.ru: "Насколько быстро бак теряет скорость, когда тормозит: жидкость идёт вперёд."], group: "Движение"),
            size("shakeAmplitude", 0.01, 0...10, ru: ["размах качания", "амплитуда"], uk: ["амплітуда"], en: ["shake amplitude", "amplitude"], doc: "На сколько бак уходит в каждую сторону, когда качается.", group: "Движение"),
            ParameterSpec(
                key: "shakeFrequency", domain: .number(dimension: .angularVelocity, display: "Hz", hard: 0.01 * 2 * .pi...50 * 2 * .pi, typical: 0.2 * 2 * .pi...5 * 2 * .pi),
                defaultValue: .number(2 * .pi),
                names: [.ru: ["частота качания", "частота"], .uk: ["частота хитання", "частота"], .en: ["shake frequency", "frequency"]],
                doc: [.ru: "Сколько раз в секунду бак качается туда и обратно."], group: "Движение"),
            ParameterSpec(
                key: "duration", domain: .number(dimension: .time, display: "s", hard: 0.05...120, typical: 1...20), defaultValue: .number(5),
                names: [.ru: ["время расчёта", "длительность"], .uk: ["час розрахунку", "тривалість"], .en: ["duration", "run time"]],
                doc: [.ru: "Сколько секунд следить за жидкостью."], group: "Движение"),
        ])

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) { try registry.register(tank) }

    /// The tank `id` as the solver takes it, `cells` along its length, in air at 20 °C and one atmosphere, and its width, m. A tank
    /// whose liquid would not move, does not fit or is not liquid at its temperature is refused with the reason.
    public static func setup(of id: ComponentID, in graph: ModelGraph, cells: Int) throws(Problem) -> (setup: FoamTank.Setup, width: Double) {
        guard graph.components[id]?.kind == tank.kind else { throw Problem("\(id.raw) is not a tank") }
        func number(_ key: ParamKey) -> Double {
            guard case .number(let value) = graph.value(of: id, key: key, registry: FlowKinds.registry) else { preconditionFailure("a tank has no number \(key.raw)") }
            return value
        }
        guard case .choice(let liquidID) = graph.value(of: id, key: "liquid", registry: FlowKinds.registry), let medium = TunnelMedium(id: liquidID),
            case .choice(let motionID) = graph.value(of: id, key: "motion", registry: FlowKinds.registry)
        else { preconditionFailure("a tank has no liquid or motion") }
        let (length, height, level) = (number("length"), number("height"), number("level"))
        func text(_ value: Double) -> String { String(format: "%g", value) }
        guard level < height else { throw Problem("the liquid's level, \(text(level)) m, is not under the tank's top at \(text(height)) m") }
        var column: FoamTank.Column?
        let (columnWidth, columnHeight) = (number("columnWidth"), number("columnHeight"))
        if columnWidth > 0 || columnHeight > 0 {
            guard columnWidth > 0, columnWidth < length else { throw Problem("the column's width, \(text(columnWidth)) m, must be above 0 and under the tank's length, \(text(length)) m") }
            guard columnHeight > level, columnHeight <= height else {
                throw Problem("the column's height, \(text(columnHeight)) m, must be over the level, \(text(level)) m, and within the tank's \(text(height)) m")
            }
            column = FoamTank.Column(width: columnWidth, height: columnHeight)
        }
        guard level > 0 || column != nil else { throw Problem("the tank is empty: give it a level or a column of liquid") }
        let motion: FoamTank.Motion
        switch motionID {
        case "brake": motion = .brake(number("deceleration"))
        case "shake": motion = .shake(amplitude: number("shakeAmplitude"), frequency: number("shakeFrequency") / (2 * .pi))
        default: motion = .rest
        }
        switch motion {
        case .rest where column == nil, .brake(0) where column == nil:
            throw Problem("nothing would move: give the liquid a column to fall, or brake or shake the tank")
        case .shake(let amplitude, _) where amplitude == 0 && column == nil:
            throw Problem("nothing would move: the shake's amplitude is 0")
        default: break
        }
        let liquid: TunnelFluid, air: TunnelFluid
        do {
            liquid = try medium.fluid(temperature: number("temperature"), pressure: 101_325)
            air = try TunnelMedium.air.fluid(temperature: 293.15, pressure: 101_325)
        } catch TunnelError.notLiquid(let name, let from, let to) {
            throw Problem("\(name) is liquid from \(text(from - 273.15)) to \(text(to - 273.15)) °C")
        } catch { throw Problem("\(error)") }
        let setup = FoamTank.Setup(
            length: length, height: height, level: level, column: column, liquid: .init(density: liquid.density, viscosity: liquid.kinematicViscosity),
            air: .init(density: air.density, viscosity: air.kinematicViscosity), motion: motion, duration: number("duration"), cells: cells)
        return (setup, number("width"))
    }

    private static func size(
        _ key: String, _ value: Double, _ hard: ClosedRange<Double>, ru: [String], uk: [String], en: [String], doc: String, group: String = "Бак"
    ) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: .length, display: "m", hard: hard, typical: hard), defaultValue: .number(value),
            names: [.ru: ru, .uk: uk, .en: en], doc: [.ru: doc], group: group)
    }
}

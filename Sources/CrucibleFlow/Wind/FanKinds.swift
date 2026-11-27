import CrucibleCore
import Foundation
import simd

/// A fan or a propeller that stands in the tunnel's air and blows: where it is, which way it blows, its size, and how hard it
/// pushes — by the two numbers of its passport, by the points of its curve, or by its thrust.
public enum FanKinds {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// A fan as the solver takes it, in the model's axes: SI.
    public struct Fan: Sendable, Equatable {
        public var id: ComponentID
        /// The middle of the ring the blades sweep, and the way the air is blown, a unit vector.
        public var centre: SIMD3<Double>
        public var direction: SIMD3<Double>
        /// The blades' outer radius, the hub's radius, and the ring's thickness along the axis.
        public var radius: Double
        public var hub: Double
        public var depth: Double
        /// Pa the fan adds against m³/s through it.
        public var curve: FanCurve

        /// m² the blades sweep.
        public var area: Double { .pi * (radius * radius - hub * hub) }
    }

    public static let fan = ComponentSpec(
        kind: "fan",
        names: [.ru: "Вентилятор", .uk: "Вентилятор", .en: "Fan"],
        parameters: [
            place("x", ru: ["x", "положение по x"], doc: "Центр вентилятора в осях модели."),
            place("y", ru: ["y", "положение по y"], doc: "Центр вентилятора в осях модели."),
            place("z", ru: ["z", "высота", "положение по z"], doc: "Центр вентилятора в осях модели."),
            angle("azimuth", ru: ["куда дует", "азимут", "направление"], en: ["blowing direction", "azimuth"], doc: "Куда дует вентилятор, в горизонтальной плоскости от оси x модели против часовой стрелки, если смотреть сверху: 0° — вдоль +x, 90° — вдоль +y, 180° — навстречу x."),
            angle("elevation", ru: ["наклон вверх", "подъём"], en: ["elevation", "tilt"], doc: "На сколько струя наклонена вверх от горизонта: 90° — дует вверх, −90° — вниз."),
            ParameterSpec(
                key: "diameter", domain: .number(dimension: .length, display: "mm", hard: 0.005...10, typical: 0.04...1), defaultValue: .number(0.12),
                names: [.ru: ["диаметр", "диаметр вентилятора", "размер"], .uk: ["діаметр"], .en: ["diameter", "size"]],
                doc: [.ru: "Диаметр по концам лопастей."], group: "Вентилятор"),
            ParameterSpec(
                key: "hub", domain: .number(dimension: .length, display: "mm", hard: 0...5, typical: 0...0.3), defaultValue: .number(0),
                names: [.ru: ["диаметр втулки", "втулка"], .uk: ["діаметр втулки"], .en: ["hub diameter", "hub"]],
                doc: [.ru: "Диаметр втулки в середине: через неё воздух не идёт."], group: "Вентилятор", level: .engineer),
            ParameterSpec(
                key: "depth", domain: .number(dimension: .length, display: "mm", hard: 0.001...1, typical: 0.01...0.1), defaultValue: .number(0.025),
                names: [.ru: ["глубина", "толщина вентилятора"], .uk: ["глибина"], .en: ["depth", "thickness"]],
                doc: [.ru: "Толщина вентилятора вдоль оси: на ней воздух получает давление."], group: "Вентилятор", level: .engineer),
            ParameterSpec(
                key: "drive",
                domain: .choice([
                    ChoiceOption(id: "passport", names: [.ru: ["по паспорту", "расход и давление"], .uk: ["за паспортом"], .en: ["passport", "free flow and shut-off pressure"]]),
                    ChoiceOption(id: "curve", names: [.ru: ["по кривой", "кривая"], .uk: ["за кривою"], .en: ["curve"]]),
                    ChoiceOption(id: "thrust", names: [.ru: ["по тяге", "тяга", "винт"], .uk: ["за тягою"], .en: ["thrust", "propeller"]]),
                ]),
                defaultValue: .choice("passport"),
                names: [.ru: ["чем задан", "как задан вентилятор"], .uk: ["чим заданий"], .en: ["given by", "drive"]],
                doc: [.ru: "Вентилятор задан двумя числами паспорта (расход без сопротивления и давление при закрытом выходе — между ними прямая), точками кривой или тягой, как винт."],
                group: "Вентилятор"),
            ParameterSpec(
                key: "freeFlow", domain: .number(dimension: .volumeFlow, display: "m3/h", hard: 1e-6...1000, typical: 0.001...10), defaultValue: .number(0.03),
                names: [.ru: ["расход", "расход без сопротивления", "производительность"], .uk: ["витрата"], .en: ["free flow", "flow rate", "airflow"]],
                doc: [.ru: "Расход, который вентилятор даёт, когда ему ничто не мешает. Значение по умолчанию — пример (108 м³/ч), а не паспорт какой-то модели."],
                group: "Вентилятор"),
            ParameterSpec(
                key: "shutOff", domain: .number(dimension: .pressure, display: "Pa", hard: 0.01...100_000, typical: 5...2000), defaultValue: .number(30),
                names: [.ru: ["давление", "статическое давление", "напор"], .uk: ["тиск"], .en: ["shut-off pressure", "static pressure"]],
                doc: [.ru: "Давление, которое вентилятор держит при закрытом выходе. Значение по умолчанию — пример (30 Па), а не паспорт какой-то модели."],
                group: "Вентилятор"),
            ParameterSpec(
                key: "curve", domain: .words, defaultValue: .text(""),
                names: [.ru: ["кривая вентилятора", "точки кривой"], .uk: ["крива вентилятора"], .en: ["fan curve", "curve points"]],
                doc: [.ru: "Точки паспортной кривой: расход в м³/ч и давление в Па через пробел, точки через «;», расход растёт: «0 30; 54 20; 108 0»."],
                group: "Вентилятор"),
            ParameterSpec(
                key: "thrust", domain: .number(dimension: .force, display: "N", hard: 0.001...100_000, typical: 0.1...1000), defaultValue: .number(1),
                names: [.ru: ["тяга"], .uk: ["тяга"], .en: ["thrust"]],
                doc: [.ru: "Сила, с которой винт толкает воздух: одна и та же при любом расходе."], group: "Вентилятор"),
        ])

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) { try registry.register(fan) }

    /// The fans right under `parent`, sorted by id.
    public static func fans(under parent: ComponentID, in graph: ModelGraph) throws(Problem) -> [Fan] {
        var fans: [Fan] = []
        for id in graph.components.values.filter({ $0.parent == parent && $0.kind == fan.kind }).map(\.id).sorted() { fans.append(try fan(id, in: graph)) }
        return fans
    }

    /// The fan `id` as the solver takes it; one whose numbers make no fan is refused with the reason.
    public static func fan(_ id: ComponentID, in graph: ModelGraph) throws(Problem) -> Fan {
        guard graph.components[id]?.kind == fan.kind else { throw Problem("\(id.raw) is not a fan") }
        func number(_ key: ParamKey) -> Double {
            guard case .number(let value) = graph.value(of: id, key: key, registry: FlowKinds.registry) else { preconditionFailure("a fan has no number \(key.raw)") }
            return value
        }
        guard case .choice(let drive) = graph.value(of: id, key: "drive", registry: FlowKinds.registry),
            case .text(let words) = graph.value(of: id, key: "curve", registry: FlowKinds.registry)
        else { preconditionFailure("a fan has no drive or curve") }
        let (radius, hub) = (number("diameter") / 2, number("hub") / 2)
        guard hub < radius else { throw Problem("the hub, \(text(2 * hub * 1000)) mm, leaves no blades in a fan of \(text(2 * radius * 1000)) mm") }
        let area = Double.pi * (radius * radius - hub * hub)
        let told = drive == "curve" ? try points(words) : []
        let curve: FanCurve
        do {
            switch drive {
            case "thrust": curve = try FanCurve(points: [.init(flow: 0, pressure: number("thrust") / area), .init(flow: 1e9, pressure: number("thrust") / area)])
            case "curve": curve = try FanCurve(points: told)
            default: curve = try FanCurve.linear(freeFlow: number("freeFlow"), shutOff: number("shutOff"))
            }
        } catch { throw Problem(error.description) }
        let (azimuth, elevation) = (number("azimuth"), number("elevation"))
        return Fan(
            id: id, centre: [number("x"), number("y"), number("z")], direction: [cos(elevation) * cos(azimuth), cos(elevation) * sin(azimuth), sin(elevation)],
            radius: radius, hub: hub, depth: number("depth"), curve: curve)
    }

    /// The points of a curve told in words: pairs of a flow in m³/h and a pressure in Pa.
    public static func points(_ words: String) throws(Problem) -> [FanCurve.Point] {
        let pairs = words.split(separator: ";").filter { !$0.allSatisfy(\.isWhitespace) }.map { $0.split(whereSeparator: \.isWhitespace).map { Double($0) } }
        let points = pairs.compactMap { pair -> FanCurve.Point? in
            guard pair.count == 2, let flow = pair[0], let pressure = pair[1] else { return nil }
            return .init(flow: flow / 3600, pressure: pressure)
        }
        guard !points.isEmpty, points.count == pairs.count else {
            throw Problem("a fan's curve is pairs of a flow in m3/h and a pressure in Pa, as \"0 30; 54 20; 108 0\": \(words)")
        }
        return points
    }

    private static func text(_ value: Double) -> String { String(format: "%g", value) }

    private static func place(_ key: String, ru: [String], doc: String) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: .length, display: "m", hard: -1000...1000, typical: -10...10), defaultValue: .number(0),
            names: [.ru: ru, .en: [key]], doc: [.ru: doc], group: "Положение")
    }

    private static func angle(_ key: String, ru: [String], en: [String], doc: String) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: .dimensionless, display: "deg", hard: -Double.pi...Double.pi, typical: -Double.pi...Double.pi),
            defaultValue: .number(0), names: [.ru: ru, .en: en], doc: [.ru: doc], group: "Положение")
    }
}

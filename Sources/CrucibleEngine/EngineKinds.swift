import CrucibleChem
import CrucibleCore
import Foundation

/// The engine and the fuel as components of the model: every number the bench reads is a parameter with its unit and range, and
/// an engine burns the preset its `fuel` names unless a fuel of one's own stands under it.
public enum EngineKinds {
    private static func number(
        _ key: String, _ dimension: CrucibleCore.Dimension, _ display: UnitSymbol, hard: ClosedRange<Double>, typical: ClosedRange<Double>, _ value: Double,
        ru: [String], en: [String], doc: String, group: String, level: Level = .novice
    ) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: dimension, display: display, hard: hard, typical: typical), defaultValue: .number(value),
            names: [.ru: ru, .en: en], doc: [.ru: doc], group: group, level: level)
    }

    private static func millimetres(_ key: String, _ value: Double, hard: ClosedRange<Double>, typical: ClosedRange<Double>, ru: [String], en: [String], doc: String, group: String, level: Level = .novice) -> ParameterSpec {
        number(key, .length, "mm", hard: hard.lowerBound / 1000...hard.upperBound / 1000, typical: typical.lowerBound / 1000...typical.upperBound / 1000, value / 1000, ru: ru, en: en, doc: doc, group: group, level: level)
    }

    private static func degrees(_ key: String, _ value: Double, hard: ClosedRange<Double>, typical: ClosedRange<Double>, ru: [String], en: [String], doc: String, group: String, level: Level = .engineer) -> ParameterSpec {
        let radian = Double.pi / 180
        return number(key, .dimensionless, "deg", hard: hard.lowerBound * radian...hard.upperBound * radian, typical: typical.lowerBound * radian...typical.upperBound * radian, value * radian, ru: ru, en: en, doc: doc, group: group, level: level)
    }

    private static func choice(_ key: String, _ options: [(String, [String], [String])], _ value: String, ru: [String], en: [String], doc: String, group: String, level: Level = .novice) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .choice(options.map { ChoiceOption(id: $0.0, names: [.ru: $0.1, .en: $0.2]) }), defaultValue: .choice(value),
            names: [.ru: ru, .en: en], doc: [.ru: doc], group: group, level: level)
    }

    private static let geometry: [ParameterSpec] = [
            millimetres("bore", 86, hard: 20...300, typical: 60...110, ru: ["диаметр цилиндра", "диаметр"], en: ["bore"], doc: "Диаметр цилиндра.", group: "Геометрия"),
            millimetres("stroke", 86, hard: 20...300, typical: 60...110, ru: ["ход поршня", "ход"], en: ["stroke"], doc: "Ход поршня, удвоенный радиус кривошипа.", group: "Геометрия"),
            millimetres("rod", 143, hard: 40...600, typical: 100...200, ru: ["длина шатуна", "шатун"], en: ["rod length", "connecting rod"], doc: "Межосевое расстояние шатуна.", group: "Геометрия", level: .engineer),
            number("compressionRatio", .dimensionless, "1", hard: 4...25, typical: 8...14, 10, ru: ["степень сжатия"], en: ["compression ratio"], doc: "Полный объём цилиндра к объёму камеры сгорания.", group: "Геометрия"),
    ]

    private static let arrangement: [ParameterSpec] = [
            ParameterSpec(key: "cylinders", domain: .integer(1...16), defaultValue: .integer(4), names: [.ru: ["число цилиндров", "цилиндры"], .en: ["cylinders"]], doc: [.ru: "Сколько цилиндров; какие числа строятся, зависит от компоновки."], group: "Компоновка"),
            choice("layout", [("inline", ["рядный"], ["inline"]), ("vee", ["V-образный", "V"], ["vee", "V"]), ("boxer", ["оппозитный", "оппозит"], ["boxer", "flat"])], "inline", ru: ["компоновка"], en: ["layout"], doc: "Как стоят цилиндры: в ряд, двумя рядами под углом, или напротив друг друга.", group: "Компоновка"),
            degrees("bankAngle", 90, hard: 10...180, typical: 60...120, ru: ["угол развала"], en: ["bank angle", "vee angle"], doc: "Угол между рядами V-образного мотора.", group: "Компоновка"),
            millimetres("cylinderSpacing", 90, hard: 30...400, typical: 80...130, ru: ["шаг цилиндров"], en: ["cylinder spacing", "bore spacing"], doc: "Расстояние между соседними шейками или цилиндрами вдоль вала: от него моменты неуравновешенности.", group: "Компоновка", level: .expert),
            number("reciprocatingMass", .mass, "kg", hard: 0.01...50, typical: 0.2...1.5, 0.5, ru: ["возвратно-поступательная масса"], en: ["reciprocating mass"], doc: "Поршень, палец, кольца и верхняя часть шатуна одного цилиндра: от неё силы инерции.", group: "Компоновка", level: .expert),
    ]

    private static let valves: [ParameterSpec] = [
            ParameterSpec(key: "valvesPerCylinder", domain: .integer(1...3), defaultValue: .integer(2), names: [.ru: ["клапанов каждого вида на цилиндр"], .en: ["valves of each kind per cylinder"]], doc: [.ru: "2 у четырёхклапанной головки, 1 у двухклапанной."], group: "Клапаны", level: .engineer),
            millimetres("intakeValve", 32, hard: 5...120, typical: 25...60, ru: ["диаметр впускного клапана"], en: ["intake valve diameter"], doc: "Диаметр тарелки впускного клапана.", group: "Клапаны", level: .engineer),
            millimetres("exhaustValve", 28, hard: 5...120, typical: 20...50, ru: ["диаметр выпускного клапана"], en: ["exhaust valve diameter"], doc: "Диаметр тарелки выпускного клапана.", group: "Клапаны", level: .engineer),
            millimetres("intakeLift", 9.5, hard: 1...30, typical: 6...14, ru: ["подъём впускного клапана"], en: ["intake lift"], doc: "Наибольший подъём впускного клапана.", group: "Клапаны", level: .engineer),
            millimetres("exhaustLift", 8.5, hard: 1...30, typical: 6...14, ru: ["подъём выпускного клапана"], en: ["exhaust lift"], doc: "Наибольший подъём выпускного клапана.", group: "Клапаны", level: .engineer),
            number("valveDischarge", .dimensionless, "1", hard: 0.2...1, typical: 0.4...0.75, 0.45, ru: ["коэффициент расхода клапана"], en: ["valve discharge coefficient"], doc: "Доля площади завесы, через которую газ проходит как через чистое отверстие. 0,45 подобрано вместе с длительностью горения и трением по паспортам трёх моторов (Validation/refs/engines.json).", group: "Клапаны", level: .expert),
    ]

    private static let timing: [ParameterSpec] = [
            degrees("intakeOpens", 10, hard: -60...90, typical: 0...40, ru: ["открытие впуска до ВМТ"], en: ["intake opens before top dead centre"], doc: "Угол коленвала до верхней мёртвой точки, когда открывается впуск.", group: "Фазы"),
            degrees("intakeCloses", 50, hard: -40...120, typical: 30...80, ru: ["закрытие впуска после НМТ"], en: ["intake closes after bottom dead centre"], doc: "Угол после нижней мёртвой точки, когда закрывается впуск.", group: "Фазы"),
            degrees("exhaustOpens", 50, hard: 0...120, typical: 30...80, ru: ["открытие выпуска до НМТ"], en: ["exhaust opens before bottom dead centre"], doc: "Угол до нижней мёртвой точки, когда открывается выпуск.", group: "Фазы"),
            degrees("exhaustCloses", 10, hard: -60...90, typical: 0...40, ru: ["закрытие выпуска после ВМТ"], en: ["exhaust closes after top dead centre"], doc: "Угол после верхней мёртвой точки, когда закрывается выпуск.", group: "Фазы"),
    ]

    private static let breathing: [ParameterSpec] = [
            number("intakePressure", .pressure, "bar", hard: 0.1e5...6e5, typical: 0.3e5...2.5e5, 1e5, ru: ["давление во впуске"], en: ["intake pressure", "manifold pressure"], doc: "Давление во впускном коллекторе: меньше атмосферного — дроссель прикрыт. С наддувом это давление воздуха снаружи, а во впуске его держит наддув.", group: "Впуск и выпуск"),
            number("intakeTemperature", .temperature, "degC", hard: 230...450, typical: 260...340, 300, ru: ["температура во впуске"], en: ["intake temperature"], doc: "Температура воздуха во впускном коллекторе; с наддувом — воздуха снаружи.", group: "Впуск и выпуск"),
            number("intakeHumidity", .dimensionless, "%", hard: 0...1, typical: 0...1, 0, ru: ["влажность воздуха", "относительная влажность"], en: ["air humidity", "relative humidity"], doc: "Относительная влажность воздуха при давлении и температуре впуска (с наддувом — снаружи). Пар занимает место воздуха: в сырой жаркий день мотор слабее.", group: "Впуск и выпуск"),
            number("exhaustPressure", .pressure, "bar", hard: 0.5e5...6e5, typical: 0.95e5...1.5e5, 1.05e5, ru: ["давление в выпуске"], en: ["exhaust pressure", "back pressure"], doc: "Давление в выпускном коллекторе.", group: "Впуск и выпуск", level: .engineer),
    ]

    private static let fueling: [ParameterSpec] = [
            choice("fuel", fuelOptions, "95", ru: ["топливо", "горючее"], en: ["fuel"], doc: "Пресет топлива; своё топливо — компонент «Топливо» внутри двигателя.", group: "Топливо"),
            choice("delivery", [("port", ["во впуск", "распределённый впрыск"], ["port", "port injection"]), ("direct", ["в цилиндр", "непосредственный впрыск"], ["direct", "direct injection"])], "port", ru: ["подача топлива", "впрыск"], en: ["fuel delivery", "injection"], doc: "Во впуск: газ вытесняет воздух, испарение жидкости отчасти охлаждает заряд. В цилиндр: двигатель дышит воздухом, топливо входит после закрытия впуска.", group: "Топливо"),
            number("lambda", .dimensionless, "1", hard: 0.4...4, typical: 0.8...1.5, 1, ru: ["лямбда", "коэффициент избытка воздуха"], en: ["lambda", "excess air ratio"], doc: "Воздух к нужному для полного сгорания: 1 — стехиометрия, меньше — богато, больше — бедно.", group: "Топливо"),
            number("portCooling", .dimensionless, "%", hard: 0...1, typical: 0.1...0.6, 0.3, ru: ["доля охлаждения заряда при впрыске во впуск"], en: ["port cooling share"], doc: "Какую долю теплоты испарения жидкое топливо берёт у заряда во впуске; остальное — у стенок канала и клапана. 0,3 — оценка, не проверено.", group: "Топливо", level: .expert),
    ]

    private static let cooling: [ParameterSpec] = [
            choice("coolant", [("water", ["вода"], ["water"]), ("ethylene", ["этиленгликоль с водой", "тосол", "антифриз"], ["ethylene glycol", "antifreeze"]), ("propylene", ["пропиленгликоль с водой"], ["propylene glycol"])], "ethylene", ru: ["охлаждающая жидкость", "охлаждение"], en: ["coolant"], doc: "Вода или вода с гликолем: от неё теплоотдача со стенки, замерзание и кипение.", group: "Охлаждение"),
            number("glycolShare", .dimensionless, "%", hard: 0...0.6, typical: 0.3...0.6, 0.5, ru: ["доля гликоля"], en: ["glycol share"], doc: "Доля гликоля по объёму; таблицы замерзания и кипения кончаются на 60 %.", group: "Охлаждение"),
            number("coolantTemperature", .temperature, "degC", hard: 273.15...420, typical: 343...383, 363.15, ru: ["температура охлаждающей жидкости"], en: ["coolant temperature"], doc: "Температура жидкости в рубашке.", group: "Охлаждение", level: .engineer),
    ]

    private static let circuit: [ParameterSpec] = [
            number("pumpFlow", .volumeFlow, "L/s", hard: 0.01e-3...20e-3, typical: 0.5e-3...3e-3, 1.5e-3, ru: ["расход насоса", "производительность насоса"], en: ["coolant pump flow"], doc: "Сколько жидкости гонит насос на оборотах `pumpReference`; расход растёт с оборотами двигателя.", group: "Контур охлаждения", level: .engineer),
            number("pumpReference", .angularVelocity, "rpm", hard: 500 * .pi / 30...10000 * .pi / 30, typical: 2000 * .pi / 30...4000 * .pi / 30, 3000 * .pi / 30, ru: ["обороты для расхода насосов"], en: ["pump reference speed"], doc: "На каких оборотах двигателя заданы расходы насосов жидкости и масла.", group: "Контур охлаждения", level: .expert),
            number("thermostatOpens", .temperature, "degC", hard: 300...400, typical: 350...368, 361.15, ru: ["термостат открывается"], en: ["thermostat opens"], doc: "Ниже этой температуры вся жидкость идёт мимо радиатора.", group: "Контур охлаждения"),
            number("thermostatFull", .temperature, "degC", hard: 305...410, typical: 360...378, 373.15, ru: ["термостат открыт полностью"], en: ["thermostat fully open"], doc: "Выше этой температуры вся жидкость идёт через радиатор.", group: "Контур охлаждения"),
            number("radiatorArea", .area, "m2", hard: 0.01...5, typical: 0.1...0.8, 0.3, ru: ["площадь радиатора"], en: ["radiator face area"], doc: "Площадь лица радиатора, через которое идёт воздух.", group: "Контур охлаждения"),
            number("radiatorConductance", .thermalConductance, "W/K", hard: 10...20000, typical: 300...3000, 1000, ru: ["проводимость радиатора", "теплоотдача радиатора"], en: ["radiator conductance", "radiator UA"], doc: "UA радиатора при `ratedAirSpeed` через лицо; растёт как расход воздуха в степени 0,6.", group: "Контур охлаждения", level: .engineer),
            number("ratedAirSpeed", .velocity, "m/s", hard: 0.5...40, typical: 3...10, 5, ru: ["скорость воздуха для проводимости радиатора"], en: ["radiator rated air speed"], doc: "При какой скорости воздуха через лицо радиатора задана его проводимость.", group: "Контур охлаждения", level: .expert),
            number("ramShare", .dimensionless, "%", hard: 0...1, typical: 0.2...0.6, 0.4, ru: ["доля скорости через решётку"], en: ["grille ram share"], doc: "Какая доля скорости машины доходит до лица радиатора через решётку.", group: "Контур охлаждения", level: .engineer),
            number("fanSpeed", .velocity, "m/s", hard: 0...20, typical: 2...6, 4, ru: ["скорость воздуха от вентилятора"], en: ["fan air speed"], doc: "Какую скорость воздуха через радиатор даёт вентилятор; 0 — вентилятора нет.", group: "Контур охлаждения", level: .engineer),
            number("fanOn", .temperature, "degC", hard: 300...410, typical: 365...380, 373.15, ru: ["вентилятор включается"], en: ["fan switches on"], doc: "Выше этой температуры жидкости вентилятор работает.", group: "Контур охлаждения"),
            number("oilShare", .dimensionless, "%", hard: 0...1, typical: 0.4...0.8, 0.6, ru: ["доля трения в масло"], en: ["friction share into the oil"], doc: "Какая доля тепла трения уходит в масло (подшипники, распредвал); остальное — через гильзу в жидкость. 0,6 — оценка, не проверено.", group: "Контур охлаждения", level: .expert),
            number("oilCoolerConductance", .thermalConductance, "W/K", hard: 0...5000, typical: 50...400, 150, ru: ["проводимость маслоохладителя"], en: ["oil cooler conductance"], doc: "UA маслоохладителя «масло — жидкость»; 0 — его нет.", group: "Контур охлаждения", level: .engineer),
            number("sumpConductance", .thermalConductance, "W/K", hard: 0...500, typical: 5...40, 15, ru: ["теплоотдача картера"], en: ["sump conductance"], doc: "Сколько ватт на кельвин картер отдаёт воздуху вокруг.", group: "Контур охлаждения", level: .expert),
            number("oilFlow", .volumeFlow, "L/s", hard: 0.01e-3...5e-3, typical: 0.1e-3...1e-3, 0.4e-3, ru: ["расход масляного насоса"], en: ["oil pump flow"], doc: "Сколько масла гонит насос на оборотах `pumpReference`.", group: "Контур охлаждения", level: .engineer),
    ]

    private static let burning: [ParameterSpec] = [
            degrees("burnDuration", 40, hard: 5...150, typical: 30...70, ru: ["длительность горения"], en: ["burn duration"], doc: "Углы коленвала от искры до конца горения по Вибе; искра ставится так, чтобы половина сгорела на 8° после ВМТ. 40° подобрано по паспортам трёх моторов.", group: "Горение"),
            number("combustionEfficiency", .dimensionless, "%", hard: 0.5...1, typical: 0.9...0.99, 0.98, ru: ["полнота сгорания"], en: ["combustion efficiency"], doc: "Доля заряда, которая сгорает.", group: "Горение", level: .engineer),
            number("wallTemperature", .temperature, "degC", hard: 300...800, typical: 380...550, 450, ru: ["температура стенок"], en: ["wall temperature"], doc: "Средняя температура стенок камеры для теплоотдачи по Вошни.", group: "Горение", level: .engineer),
    ]

    private static let limits: [ParameterSpec] = [
            number("frictionScale", .dimensionless, "1", hard: 0.2...4, typical: 0.3...1.6, 0.5, ru: ["множитель трения"], en: ["friction scale"], doc: "Во сколько раз трение больше, чем по Чену–Флинну с ходовыми константами. 0,5 подобрано по паспортам трёх моторов: часть его покрывает наполнение, которого не хватает без волн во впуске (S5).", group: "Пределы", level: .expert),
            number("pressureLimit", .pressure, "bar", hard: 10e5...400e5, typical: 60e5...200e5, 120e5, ru: ["предел давления"], en: ["peak pressure limit"], doc: "Пиковое давление в цилиндре, на которое он рассчитан.", group: "Пределы", level: .engineer),
            number("idle", .angularVelocity, "rpm", hard: 100 * .pi / 30...3000 * .pi / 30, typical: 600 * .pi / 30...1200 * .pi / 30, 1000 * .pi / 30, ru: ["нижние обороты стенда", "холостой ход"], en: ["lowest bench speed", "idle"], doc: "С каких оборотов стенд снимает кривые.", group: "Пределы"),
            number("redline", .angularVelocity, "rpm", hard: 500 * .pi / 30...20000 * .pi / 30, typical: 4000 * .pi / 30...9000 * .pi / 30, 7000 * .pi / 30, ru: ["отсечка", "максимальные обороты"], en: ["redline", "rev limit"], doc: "До каких оборотов стенд снимает кривые.", group: "Пределы"),
    ]

    private static let lighting: [ParameterSpec] = [
            choice("ignition", [("spark", ["искра", "искровое зажигание"], ["spark", "spark ignition"]), ("compression", ["сжатие", "дизель", "воспламенение от сжатия"], ["compression", "diesel", "compression ignition"])], "spark", ru: ["зажигание"], en: ["ignition"], doc: "Искра поджигает смесь, или топливо, впрыснутое в горячий сжатый воздух, загорается само после задержки (дизель).", group: "Горение"),
            degrees("injectionTiming", 8, hard: -30...60, typical: 0...25, ru: ["начало впрыска до ВМТ", "угол опережения впрыска"], en: ["start of injection before top dead centre", "injection timing"], doc: "Для дизеля: за сколько градусов до ВМТ начинается впрыск; от него и задержки зависит, когда топливо загорится.", group: "Горение"),
            number("knockK", .dimensionless, "1", hard: -2...2, typical: -1...1, 0, ru: ["K октанового индекса", "чувствительность к октановому"], en: ["octane index K", "Kalghatgi K"], doc: "Какое октановое число видит мотор: RON − K (RON − MON). 0 — по RON; 0,5 — средний старый мотор; ниже 0 — современный с наддувом и прямым впрыском (Калгатги).", group: "Горение", level: .engineer),
    ]

    private static let lubrication: [ParameterSpec] = [
            choice("oilGrade", EngineOil.grades.map { ($0.grade, [$0.grade], [$0.grade]) }, EngineOil.reference.oil.grade, ru: ["масло", "класс масла", "вязкость масла"], en: ["oil", "oil grade"], doc: "Класс вязкости масла по SAE J300; гидродинамическое трение растёт как корень из вязкости.", group: "Масло"),
            number("oilTemperature", .temperature, "degC", hard: 233.15...423.15, typical: 333.15...393.15, EngineOil.reference.temperature, ru: ["температура масла"], en: ["oil temperature"], doc: "Температура масла в картере: холодное масло вязче, и мотор трёт сильнее.", group: "Масло"),
    ]

    private static let charging: [ParameterSpec] = [
            choice("charger", [("none", ["нет", "атмосферный"], ["none", "naturally aspirated"]), ("turbo", ["турбо", "турбонаддув", "турбина"], ["turbo", "turbocharger"]), ("supercharger", ["нагнетатель", "механический наддув", "компрессор"], ["supercharger"])], "none", ru: ["наддув"], en: ["charging", "forced induction"], doc: "Атмосферный мотор, турбокомпрессор на выхлопе или нагнетатель от вала. С наддувом давление и температура впуска — это воздух снаружи.", group: "Наддув"),
            number("boostPressure", .pressure, "bar", hard: 1e5...4e5, typical: 1.3e5...2.6e5, 1.8e5, ru: ["давление наддува", "давление во впуске с наддувом"], en: ["boost pressure", "manifold pressure target"], doc: "Абсолютное давление во впускном коллекторе, которое держит перепускной клапан.", group: "Наддув"),
            number("compressorEfficiency", .dimensionless, "%", hard: 0.3...0.9, typical: 0.6...0.8, 0.72, ru: ["КПД компрессора"], en: ["compressor efficiency"], doc: "Изоэнтропический КПД компрессора турбины (одно число, середина карты).", group: "Наддув", level: .engineer),
            number("turbineEfficiency", .dimensionless, "%", hard: 0.3...0.9, typical: 0.6...0.8, 0.7, ru: ["КПД турбины"], en: ["turbine efficiency"], doc: "Изоэнтропический КПД турбины.", group: "Наддув", level: .engineer),
            millimetres("turbineThroat", 20, hard: 5...100, typical: 12...40, ru: ["диаметр горла турбины", "размер турбины"], en: ["turbine throat diameter", "turbine size"], doc: "Диаметр, равный по площади тому, через что турбина пропускает газ: меньше — раньше дует, но больше противодавление.", group: "Наддув", level: .engineer),
            number("compressorChoke", .massFlow, "kg/s", hard: 0.01...5, typical: 0.05...0.5, 0.3, ru: ["запирание компрессора", "предельный расход компрессора"], en: ["compressor choke", "compressor choke flow"], doc: "Самый большой расход воздуха через компрессор при 1 бар и 25 °C (линия запирания его карты): выше этих оборотов наддув падает, и мощность не растёт.", group: "Наддув", level: .engineer),
            number("turboMechanicalEfficiency", .dimensionless, "%", hard: 0.5...1, typical: 0.9...0.98, 0.95, ru: ["механический КПД турбокомпрессора"], en: ["turbocharger mechanical efficiency"], doc: "Доля работы турбины, доходящая до компрессора.", group: "Наддув", level: .engineer),
            number("intercoolerEffectiveness", .dimensionless, "%", hard: 0...1, typical: 0.5...0.85, 0.75, ru: ["эффективность интеркулера"], en: ["intercooler effectiveness"], doc: "Какую долю нагрева в компрессоре интеркулер снимает обратно к температуре снаружи; 0 — интеркулера нет.", group: "Наддув", level: .engineer),
            number("intercoolerDrop", .pressure, "kPa", hard: 0...50e3, typical: 2e3...10e3, 5e3, ru: ["потеря давления в интеркулере"], en: ["intercooler pressure drop"], doc: "Сколько давления интеркулер теряет при 0,1 кг/с воздуха; растёт как квадрат расхода.", group: "Наддув", level: .engineer),
            number("superchargerDisplacement", .volume, "L", hard: 0.1e-3...5e-3, typical: 0.5e-3...2.5e-3, 1e-3, ru: ["объём нагнетателя за оборот"], en: ["supercharger displacement"], doc: "Сколько воздуха нагнетатель перекачивает за свой оборот.", group: "Наддув", level: .engineer),
            number("superchargerRatio", .dimensionless, "1", hard: 0.5...5, typical: 1...3, 2, ru: ["передаточное число нагнетателя"], en: ["supercharger drive ratio"], doc: "Оборотов нагнетателя на оборот коленвала.", group: "Наддув", level: .engineer),
            number("superchargerFilling", .dimensionless, "%", hard: 0.3...1, typical: 0.6...0.9, 0.8, ru: ["наполнение нагнетателя"], en: ["supercharger volumetric efficiency"], doc: "Какую долю своего объёма нагнетатель на деле подаёт.", group: "Наддув", level: .engineer),
            number("superchargerEfficiency", .dimensionless, "%", hard: 0.3...0.9, typical: 0.5...0.75, 0.6, ru: ["КПД нагнетателя"], en: ["supercharger efficiency"], doc: "Изоэнтропический КПД нагнетателя; привод берёт работу с вала.", group: "Наддув", level: .engineer),
    ]

    private static let ducting: [ParameterSpec] = [
            choice("ducts", [("none", ["нет", "без труб"], ["none"]), ("tuned", ["есть", "с трубами", "настроенные трубы"], ["pipes", "tuned pipes"])], "none", ru: ["трубы впуска и выпуска"], en: ["intake and exhaust pipes"], doc: "Без труб мотор дышит из постоянного давления и в постоянное; с трубами по ним ходят волны, и длина патрубков настраивает наполнение на свои обороты.", group: "Трубы"),
            millimetres("intakeRunnerLength", 400, hard: 30...3000, typical: 150...700, ru: ["длина впускного патрубка"], en: ["intake runner length"], doc: "Патрубок каждого цилиндра от ресивера до клапана: длиннее — настройка на меньшие обороты.", group: "Трубы", level: .engineer),
            millimetres("intakeRunnerDiameter", 40, hard: 10...200, typical: 25...60, ru: ["диаметр впускного патрубка"], en: ["intake runner diameter"], doc: "Внутренний диаметр впускного патрубка.", group: "Трубы", level: .engineer),
            number("plenumVolume", .volume, "L", hard: 0.1e-3...100e-3, typical: 1e-3...10e-3, 3e-3, ru: ["объём ресивера"], en: ["plenum volume"], doc: "Объём, где сходятся впускные патрубки.", group: "Трубы", level: .engineer),
            millimetres("intakePipeLength", 300, hard: 30...3000, typical: 100...800, ru: ["длина впускной трубы"], en: ["intake pipe length"], doc: "Труба от воздуха снаружи до ресивера.", group: "Трубы", level: .engineer),
            millimetres("intakePipeDiameter", 60, hard: 10...300, typical: 40...100, ru: ["диаметр впускной трубы"], en: ["intake pipe diameter"], doc: "Внутренний диаметр впускной трубы.", group: "Трубы", level: .engineer),
            millimetres("exhaustRunnerLength", 500, hard: 30...3000, typical: 150...1000, ru: ["длина выпускного патрубка"], en: ["exhaust runner length", "header length"], doc: "Патрубок каждого цилиндра от клапана до коллектора.", group: "Трубы", level: .engineer),
            millimetres("exhaustRunnerDiameter", 35, hard: 10...200, typical: 25...55, ru: ["диаметр выпускного патрубка"], en: ["exhaust runner diameter"], doc: "Внутренний диаметр выпускного патрубка.", group: "Трубы", level: .engineer),
            number("collectorVolume", .volume, "L", hard: 0.1e-3...100e-3, typical: 0.5e-3...5e-3, 1e-3, ru: ["объём выпускного коллектора"], en: ["collector volume"], doc: "Объём, где сходятся выпускные патрубки.", group: "Трубы", level: .engineer),
            millimetres("tailPipeLength", 1000, hard: 30...6000, typical: 300...3000, ru: ["длина выпускной трубы"], en: ["tail pipe length"], doc: "Труба от коллектора наружу.", group: "Трубы", level: .engineer),
            millimetres("tailPipeDiameter", 45, hard: 10...300, typical: 35...80, ru: ["диаметр выпускной трубы"], en: ["tail pipe diameter"], doc: "Внутренний диаметр выпускной трубы.", group: "Трубы", level: .engineer),
            number("intakeWallTemperature", .temperature, "degC", hard: 230...500, typical: 290...350, 320, ru: ["температура стенок впуска"], en: ["intake wall temperature"], doc: "Стенки впускных труб, к которым греется воздух.", group: "Трубы", level: .engineer),
            number("exhaustWallTemperature", .temperature, "degC", hard: 300...1200, typical: 500...900, 600, ru: ["температура стенок выпуска"], en: ["exhaust wall temperature"], doc: "Стенки выпускных труб, которым отдаёт тепло выхлоп.", group: "Трубы", level: .engineer),
    ]

    private static let phasing: [ParameterSpec] = [
            degrees("intakeShift", 0, hard: -60...60, typical: -30...30, ru: ["сдвиг впускного распредвала"], en: ["intake cam shift"], doc: "На сколько градусов коленвала весь впуск сдвинут позже (меньше нуля — раньше).", group: "Фазы"),
            degrees("exhaustShift", 0, hard: -60...60, typical: -30...30, ru: ["сдвиг выпускного распредвала"], en: ["exhaust cam shift"], doc: "На сколько градусов весь выпуск сдвинут позже.", group: "Фазы"),
            degrees("intakePhaser", 0, hard: 0...80, typical: 0...50, ru: ["фазовращатель впуска", "VVT впуска"], en: ["intake phaser", "intake VVT"], doc: "На сколько градусов в каждую сторону фазовращатель может повернуть впускной вал; 0 — его нет. Стенд сам ставит лучший сдвиг на каждых оборотах.", group: "Фазы"),
            degrees("exhaustPhaser", 0, hard: 0...80, typical: 0...50, ru: ["фазовращатель выпуска", "VVT выпуска"], en: ["exhaust phaser", "exhaust VVT"], doc: "То же для выпускного вала.", group: "Фазы"),
    ]

    public static let engine = ComponentSpec(
        kind: "engine", names: [.ru: "Двигатель", .uk: "Двигун", .en: "Engine"],
        parameters: geometry + arrangement + valves + timing + phasing + breathing + ducting + charging + fueling + lighting + burning + lubrication + cooling + circuit + limits)

    /// The fuel presets, each by its name and the first of its names in Cyrillic.
    private static let fuelOptions: [(String, [String], [String])] = ChemFuels.all.map { fuel in
        let russian = fuel.aliases.first { $0.range(of: "[А-Яа-я]", options: .regularExpression) != nil } ?? fuel.name
        return (fuel.name, [russian], [fuel.name] + fuel.aliases)
    }

    /// The substances a fuel of one's own may be made of, with "none" for an empty place.
    private static let substances: [(String, [String], [String])] =
        [("none", ["нет"], ["none"])] + ChemSubstances.all.map { substance in (substance.name, Array(substance.aliases.suffix(1)), [substance.name] + substance.aliases) }

    private static let parts: [ParameterSpec] = (1...4).flatMap { index -> [ParameterSpec] in
        [
            choice("part\(index)", substances, index == 1 ? "C8H18" : "none", ru: ["вещество \(index)"], en: ["substance \(index)"], doc: "Вещество из таблицы.", group: "Состав"),
            number("share\(index)", .dimensionless, "%", hard: 0...1, typical: 0...1, index == 1 ? 1 : 0, ru: ["доля \(index)"], en: ["share \(index)"], doc: "Доля вещества по основе смеси.", group: "Состав"),
        ]
    }

    private static let makeUp: [ParameterSpec] = [
        choice("basis", [("mass", ["по массе"], ["by mass"]), ("volume", ["по объёму"], ["by volume"]), ("mole", ["по молям"], ["by mole"])], "mass", ru: ["основа долей"], en: ["basis"], doc: "В чём заданы доли.", group: "Состав"),
        choice("state", [("liquid", ["жидкость"], ["liquid"]), ("gas", ["газ"], ["gas"])], "liquid", ru: ["агрегатное состояние"], en: ["state"], doc: "Жидкость испаряется, газ — нет.", group: "Состав"),
    ]

    private static let ratings: [ParameterSpec] = [("ron", "октановое число по исследовательскому методу", "RON"), ("mon", "октановое число по моторному методу", "MON"), ("cetane", "цетановое число", "cetane number"), ("methaneNumber", "метановое число", "methane number")].map { (key: String, ru: String, en: String) -> ParameterSpec in
        number(key, .dimensionless, "1", hard: 0...150, typical: 0...130, 0, ru: [ru], en: [en], doc: "Измеряется на топливе, не считается из состава; 0 — не задано.", group: "Оценки")
    }

    public static let fuel = ComponentSpec(kind: "fuel", names: [.ru: "Топливо", .uk: "Паливо", .en: "Fuel"], parameters: parts + makeUp + ratings)

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(engine)
        try registry.register(fuel)
        try ChemKinds.register(in: &registry)
    }
}

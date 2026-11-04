import CrucibleCore

/// Words and numbers for a parameter, in the interface language.
struct ParameterPresenter: Sendable {
    let lang: Lang

    var formatter: UnitFormatter { UnitFormatter(lang: lang) }

    func title(of parameter: ParameterSpec) -> String {
        capitalized(parameter.names[lang]?.first ?? parameter.names[.en]?.first ?? parameter.key.raw)
    }

    /// A dimension in words: `длина`, `скорость`; an unnamed one as SI base units, `м²·с⁻¹`.
    func dimensionName(_ dimension: Dimension) -> String {
        let named: [(Dimension, String)] = [
            (.dimensionless, "безразмерная величина"), (.length, "длина"), (.area, "площадь"), (.volume, "объём"),
            (.mass, "масса"), (.time, "время"), (.temperature, "температура"), (.velocity, "скорость"),
            (.acceleration, "ускорение"), (.force, "сила"), (.pressure, "давление"), (.energy, "энергия или момент"),
            (.power, "мощность"), (.angularVelocity, "частота вращения"), (.density, "плотность"),
        ]
        if let name = named.first(where: { $0.0 == dimension })?.1 { return name }
        let superscripts: [Character: Character] = ["-": "⁻", "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹"]
        let parts: [(String, Int8)] = [
            ("м", dimension.m), ("кг", dimension.kg), ("с", dimension.s), ("А", dimension.a), ("К", dimension.k),
            ("моль", dimension.mol), ("кд", dimension.cd),
        ]
        return parts.filter { $0.1 != 0 }.map { unit, power in
            power == 1 ? unit : unit + String(String(power).map { superscripts[$0] ?? $0 })
        }.joined(separator: "·")
    }

    /// `1 точка`, `3 точки`, `12 точек`.
    static func points(_ count: Int) -> String {
        let tens = count % 100
        let ones = count % 10
        if (11...14).contains(tens) || ones == 0 || ones >= 5 { return "\(count) точек" }
        return ones == 1 ? "\(count) точка" : "\(count) точки"
    }

    func title(of spec: ComponentSpec) -> String { spec.names[lang] ?? spec.names[.en] ?? spec.kind }

    func title(of option: ChoiceOption) -> String {
        capitalized(option.names[lang]?.first ?? option.names[.en]?.first ?? option.id)
    }

    private func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// What goes into the text field: the number without its unit, which is shown next to the field.
    func editText(_ value: ParamValue, in domain: ParamDomain) -> String {
        guard case let (.number(v), .number(dimension, display, _, _)) = (value, domain) else { return text(value, in: domain) }
        return formatter.value(Quantity(si: v, dimension: dimension), in: display, digits: 4)
    }

    func text(_ value: ParamValue, in domain: ParamDomain) -> String {
        switch (value, domain) {
        case let (.number(v), .number(dimension, display, _, _)):
            return formatter.string(Quantity(si: v, dimension: dimension), in: display, digits: 4)
        case let (.integer(v), _):
            return String(v)
        case let (.choice(id), .choice(options)):
            return options.first { $0.id == id }.map(title(of:)) ?? id
        case let (.flag(on), _):
            return on ? "вкл" : "выкл"
        case let (.points(points), _):
            return "эскиз, " + Self.points(points.count)
        case let (.text(words), _):
            return words
        default:
            return "?"
        }
    }

    /// `36–252 км/ч` for a range given in SI.
    func rangeText(_ range: ClosedRange<Double>, in domain: ParamDomain) -> String {
        guard case let .number(dimension, display, _, _) = domain else { return "\(range.lowerBound)–\(range.upperBound)" }
        let low = formatter.value(Quantity(si: range.lowerBound, dimension: dimension), in: display, digits: 3)
        let high = formatter.string(Quantity(si: range.upperBound, dimension: dimension), in: display, digits: 3)
        return "\(low)–\(high)"
    }
}

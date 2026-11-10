import CrucibleCAD
import Foundation

/// A strength study's answer in the words of the window: whether the part holds, and the numbers behind it, one line each.
enum StrengthSummary {
    static func headline(_ stress: CADStress) -> String {
        switch stress.verdict {
        case .holds: "Держит: запас \(number(stress.safetyFactor))"
        case .yieldsOnlyAtASupport: "Течёт только у опоры; вдали от опор держит, запас \(number(stress.safetyFactorAway))"
        case .yields: "Не держит: запас \(number(stress.safetyFactorAway))"
        }
    }

    static func details(_ stress: CADStress, material: CADMaterial) -> [String] {
        var lines: [String] = []
        if stress.maxVonMises > stress.maxVonMisesAway {
            lines.append(
                "Наибольшее напряжение \(number(stress.maxVonMises / 1e6)) МПа в \(number(stress.vonMisesFromSupport * 1000)) мм от опоры: "
                    + "у жёсткой опоры оно растёт с измельчением сетки, это не число детали")
        }
        lines.append("Вдали от опор \(number(stress.maxVonMisesAway / 1e6)) МПа при пределе текучести \(number(material.yieldStrength / 1e6)) МПа")
        lines.append("Сильнее всего смещается на \(number(stress.maxDisplacement * 1000)) мм")
        lines.append("Масса \(stress.mass < 1 ? "\(number(stress.mass * 1000)) г" : "\(number(stress.mass)) кг")")
        lines.append("Сетка: \(stress.elements) элементов по \(number(stress.meshSize)) мм, \(number(stress.seconds)) с")
        return lines
    }

    private static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(3)).locale(Locale(identifier: "ru_RU")))
    }
}

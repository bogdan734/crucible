import CrucibleCAD
import Foundation
import simd

/// A heat study's answer in the words of the window: where the temperature of the part settles, and, when something holds the part
/// still, whether it holds at that temperature.
enum HeatSummary {
    enum Level: Equatable { case holds, caution, yields }

    static func headline(_ heat: CADHeat) -> String {
        "От \(celsius(heat.coldest)) до \(celsius(heat.hottest)) °C"
    }

    /// Whether the held part holds, as the heat study judges it: at each point by the yield its material keeps at that point's temperature
    /// when the material has a table of that, else by the yield at room temperature. Nil when nothing holds the part.
    static func verdict(_ heat: CADHeat) -> (text: String, level: Level)? {
        guard let stress = heat.stress else { return nil }
        if heat.beyondHotTable {
            return ("Нет вердикта: деталь горячее, чем доходит таблица прочности её материала", .caution)
        }
        if let least = heat.hotSafety {
            let there = "самое слабое место при \(celsius(least.kelvin)) °C, материал держит там \(StrengthSummary.number(least.share * 100)) % предела"
            return least.factor >= 1
                ? ("Держит при своей температуре: запас \(StrengthSummary.number(least.factor)); \(there)", .holds)
                : ("Течёт там, где горячо: запас \(StrengthSummary.number(least.factor)); \(there)", .yields)
        }
        let level: Level = switch stress.verdict {
        case .holds: .holds
        case .yieldsOnlyAtASupport: .caution
        case .yields: .yields
        }
        return (StrengthSummary.headline(stress) + " (предел взят при комнатной температуре: горячая деталь слабее)", level)
    }

    static func details(_ heat: CADHeat, material: CADMaterial) -> [String] {
        var lines = [
            "Горячее всего \(celsius(heat.hottest)) °C в точке \(place(heat.hottestAt))",
            "Холоднее всего \(celsius(heat.coldest)) °C в точке \(place(heat.coldestAt))",
        ]
        if let stress = heat.stress {
            lines += StrengthSummary.details(stress, material: material).filter { !$0.hasPrefix("Сетка") }
        } else {
            lines.append("Опор нет: деталь растёт свободно и напряжения от нагрева нет")
        }
        lines.append("Сетка: \(heat.elements) элементов по \(StrengthSummary.number(heat.meshSize)) мм, \(StrengthSummary.number(heat.seconds)) с")
        return lines
    }

    /// Degrees Celsius to three digits, from kelvin.
    private static func celsius(_ kelvin: Double) -> String { StrengthSummary.number(kelvin - CADHeatStudy.zeroCelsius) }

    /// A point of the part, metres, as millimetres in its frame.
    private static func place(_ point: SIMD3<Double>) -> String {
        "(\(StrengthSummary.number(point.x * 1000)); \(StrengthSummary.number(point.y * 1000)); \(StrengthSummary.number(point.z * 1000))) мм"
    }
}

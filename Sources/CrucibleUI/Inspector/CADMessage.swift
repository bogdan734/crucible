import CrucibleCAD
import CrucibleGeometry
import Foundation

/// What the window tells the person when FreeCAD or the model refuses something to do with CAD parts.
enum CADMessage {
    static let noEngine = "FreeCAD не найден: деталь не пересобрать"

    static func describe(_ error: any Error) -> String {
        switch error {
        case let error as CADPartError:
            switch error {
            case .featureInUse(let name, by: "the result"): "Шаг «\(name)» — результат детали"
            case .featureInUse(let name, let user): "Шаг «\(name)» нужен шагу «\(user)»"
            case .unknownFeature(let name): "Нет шага «\(name)»"
            case .dangling(let name, let used): "Шаг «\(name)» строится на «\(used)», а перед ним такого нет"
            case .noFeatures: "В детали не осталось шагов"
            case .positionOutOfRange(let position, _): "Нет места номер \(position)"
            default: "\(error)"
            }
        case let error as CADError:
            switch error {
            case .engineMissing: noEngine
            case .engineDied: "Движок CAD перестал отвечать"
            case .timedOut(let seconds): "Движок CAD не ответил за \(seconds) с и был остановлен: деталь слишком тяжёлая или шаг завис, упростите её"
            case .feature(_, let name, let message): "Шаг «\(name)»: \(message)"
            case .failed(let message): message
            case .collapsed(let carried): String(format: "Деталь не держит: сдаётся примерно на %.0f %% нагрузки", carried * 100)
            }
        case let error as CADExportError:
            switch error {
            case .notExportable(let id, _): "«\(id.raw)» — не деталь и не сборка: выберите CAD-деталь или группу деталей"
            case .noParts(let id): "В группе «\(id.raw)» нет CAD-деталей"
            case .notOnePart(let id, _): "«\(id.raw)» — не одна CAD-деталь: в STL уходит одна деталь, а группу деталей записывают как STEP"
            }
        case let error as CADSheetError:
            switch error {
            case .doesNotFit(let paper): "Виды детали не умещаются на листе \(CADSheet.written(paper.size.x)) × \(CADSheet.written(paper.size.y)) мм даже в масштабе 1:1000"
            case .blankDoesNotFit: "Развёртка детали не умещается на листе 297 × 210 мм даже в масштабе 1:1000"
            case .pdfFailed: "Система не смогла сделать PDF"
            case .imageFailed: "Система не смогла нарисовать лист"
            }
        case let error as PrintCheck.Failure:
            switch error {
            case .notClosed(let open, let shared):
                "Тело детали не замкнуто (открытых рёбер: \(open), рёбер на трёх гранях и больше: \(shared)): где у него внутри, неясно, стенки не измерить"
            }
        default:
            "\(error)"
        }
    }
}

import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import Observation

/// A CAD part checked for 3D printing as the window asks for it: the thinnest wall the printer lays down, how far a face may lean
/// before it needs support, and the way up the part stands while it prints. The chat's `cad_print` makes the same check. The three
/// are kept for each part while the window is open, not in the project.
@MainActor @Observable
public final class PrintModel {
    public enum Outcome: Equatable, Sendable {
        case checked(PrintCheck.Report)
        case refused(String)
    }

    private let store: ProjectStore
    private let builder: CADPartBuilder?
    private var walls: [ComponentID: Double] = [:]
    private var angles: [ComponentID: Double] = [:]
    private var ups: [ComponentID: PrintUp] = [:]
    private var outcomes: [ComponentID: Outcome] = [:]
    /// The solid a check was made of; the check stands while the part builds the same solid, whatever it is called and wherever it is.
    private var checkedFrom: [ComponentID: CADRecipe] = [:]
    /// The part being checked.
    public private(set) var busy: ComponentID?

    /// `builder` is nil where FreeCAD is not installed, and then the limits can be set and nothing checked.
    public init(store: ProjectStore, builder: CADPartBuilder?) {
        self.store = store
        self.builder = builder
    }

    public var canRun: Bool { builder != nil }

    /// The thinnest wall of `part` that counts as a wall, mm.
    public func minWall(of part: ComponentID) -> Double { walls[part] ?? PrintCheck.usualMinWall * 1000 }

    /// How far a face of `part` may lean from the vertical before it needs support, degrees.
    public func angle(of part: ComponentID) -> Double { angles[part] ?? PrintCheck.usualOverhang }

    /// The way up the window reads the overhang for; a check measures all six.
    public func up(of part: ComponentID) -> PrintUp { ups[part] ?? PrintUp(.z) }

    /// Something that is not a number is not taken; a number out of range is taken and refused when the part is checked. A check
    /// made with another limit is of another question and no longer stands.
    public func setMinWall(_ mm: Double, of part: ComponentID) {
        guard mm.isFinite, mm != minWall(of: part) else { return }
        walls[part] = mm
        forget(part)
    }

    public func setAngle(_ degrees: Double, of part: ComponentID) {
        guard degrees.isFinite, degrees != angle(of: part) else { return }
        angles[part] = degrees
        forget(part)
    }

    /// Every way up was measured by the check, so choosing one changes what is read out of it and nothing is asked again.
    public func setUp(_ up: PrintUp, of part: ComponentID) {
        ups[part] = up
    }

    /// The last check of `part`, for as long as the part builds the solid it was made of.
    public func outcome(of part: ComponentID) -> Outcome? {
        guard let outcome = outcomes[part] else { return nil }
        guard let source = checkedFrom[part] else { return outcome }
        let recipe = try? CADPart.engineRecipe(of: part, in: store.graph, registry: store.registry)
        return recipe == source ? outcome : nil
    }

    /// Checks `part` as the model stands now, with the limits chosen. The model is not changed. If a limit is changed while the
    /// engine works, the check is of another question and is dropped.
    public func run(_ part: ComponentID) async {
        guard let builder, busy == nil, store.graph.components[part] != nil else { return }
        let wall = minWall(of: part)
        let lean = angle(of: part)
        busy = part
        forget(part)
        defer { busy = nil }
        let graph = store.graph
        var source: CADRecipe?
        let outcome: Outcome
        if !(wall > 0) {
            outcome = .refused("Предел стенки — число мм больше 0")
        } else if !(lean > 0 && lean < 90) {
            outcome = .refused("Угол нависания — число градусов, больше 0 и меньше 90")
        } else {
            do {
                source = try CADPart.engineRecipe(of: part, in: graph, registry: store.registry)
                let report = try await builder.printCheck(
                    part, in: graph, registry: store.registry, minWall: wall / 1000, overhangAngle: lean)
                outcome = report.walls.thinnest.isFinite ? .checked(report) : .refused("Ни одну стенку детали не удалось измерить")
            } catch {
                outcome = .refused(CADMessage.describe(error))
            }
        }
        guard minWall(of: part) == wall, angle(of: part) == lean else { return }
        outcomes[part] = outcome
        checkedFrom[part] = source
    }

    /// What the window says of a check, one line each: the walls, the overhang for the way up chosen, and a better way up when
    /// there is one. Lengths are in mm and areas in mm².
    static func lines(of report: PrintCheck.Report, up: PrintUp) -> [String] {
        guard let chosen = report.orientations.first(where: { $0.up == up }), let best = report.orientations.first else { return [] }
        let walls = report.walls
        var lines: [String] = []
        if walls.thinArea > 0 {
            lines.append(
                "Тонко: самая тонкая стенка \(millimetres(walls.thinnest)) мм, меньше \(millimetres(walls.limit)) мм — "
                    + "на \(squareMillimetres(walls.thinArea)) мм² (\(share(walls.thinArea, of: report.surface)) поверхности)")
        } else {
            lines.append("Стенки не тоньше \(millimetres(walls.limit)) мм: самая тонкая \(millimetres(walls.thinnest)) мм")
        }
        guard chosen.area > 0 else {
            lines.append("\(chosen.up.name) вверх: ничего не нависает круче \(CADSheet.written(chosen.angle))°")
            return lines
        }
        lines.append(
            "\(chosen.up.name) вверх: нависает \(squareMillimetres(chosen.area)) мм² (\(share(chosen.area, of: report.surface))), нужны опоры")
        if best.up != chosen.up, best.area < chosen.area {
            let supports = best.area == 0 ? "без опор" : "нависает \(squareMillimetres(best.area)) мм²"
            lines.append("Лучше \(best.up.name) вверх: \(supports), высота \(millimetres(best.height)) мм")
        }
        return lines
    }

    static func millimetres(_ metres: Double) -> String { CADSheet.written(metres * 1000) }

    static func squareMillimetres(_ area: Double) -> String { CADSheet.written(area * 1e6, decimals: 0) }

    private static func share(_ area: Double, of surface: Double) -> String {
        "\(Int((surface > 0 ? 100 * area / surface : 0).rounded())) %"
    }

    private func forget(_ part: ComponentID) {
        outcomes[part] = nil
        checkedFrom[part] = nil
    }
}

import CoreGraphics
import CrucibleCAD
import CrucibleCore
import Foundation
import Observation

/// A sheet-metal CAD part laid flat as the window asks for it: the k its bends are laid out with, the blank FreeCAD's recipe gives
/// with a picture of its sheet to look at, and the sheet written as PDF, SVG or DXF. The chat's `cad_flat` makes the same sheet.
/// The k is kept for each part while the window is open, not in the project.
@MainActor @Observable
public final class FlatModel {
    public enum Outcome: Equatable, Sendable {
        case laid(CADFlatPattern, CADSheet)
        case refused(String)
    }

    /// What a layout was made of: the solid and the name in the title block. It stands while both are what they were.
    private struct Source: Equatable {
        let recipe: CADRecipe
        let name: String
    }

    private let store: ProjectStore
    private let builder: CADPartBuilder?
    private var chosen: [ComponentID: Double] = [:]
    private var outcomes: [ComponentID: Outcome] = [:]
    private var laidFrom: [ComponentID: Source] = [:]
    /// The pictures go with the outcomes; the window reads one only together with its outcome.
    @ObservationIgnored private var pictures: [ComponentID: CGImage] = [:]
    /// The part being laid flat.
    public private(set) var busy: ComponentID?

    /// `builder` is nil where FreeCAD is not installed, and then k can be set and nothing laid flat.
    public init(store: ProjectStore, builder: CADPartBuilder?) {
        self.store = store
        self.builder = builder
    }

    public var canRun: Bool { builder != nil }

    /// True when the part's result is a flange: a flat pattern is laid out of a sheet and the walls bent from it, and of nothing else.
    public func isSheetMetal(_ part: ComponentID) -> Bool {
        guard let component = store.graph.components[part], let recipe = try? CADPart.recipe(of: component) else { return false }
        let last = recipe.result.flatMap { id in recipe.features.first { $0.id == id } } ?? recipe.features.last
        return last?.kind == .flange
    }

    /// The k the bends of `part` are laid out with.
    public func k(of part: ComponentID) -> Double { chosen[part] ?? CADFlatPattern.defaultK }

    /// Lays the bends of `part` out with `k`; the layout made with the old k no longer stands. Something that is not a number is
    /// not taken, and a number outside 0 to 1 is taken and refused when the part is laid flat.
    public func setK(_ k: Double, of part: ComponentID) {
        guard k.isFinite, k != self.k(of: part) else { return }
        chosen[part] = k
        forget(part)
    }

    /// The last layout of `part`, for as long as its solid and its name are the ones it was made of.
    public func outcome(of part: ComponentID) -> Outcome? {
        guard let outcome = outcomes[part] else { return nil }
        guard let source = laidFrom[part] else { return outcome }
        let recipe = try? CADPart.engineRecipe(of: part, in: store.graph, registry: store.registry)
        return recipe == source.recipe && store.graph.components[part]?.name == source.name ? outcome : nil
    }

    /// The picture of the sheet that `outcome(of:)` holds.
    public func picture(of part: ComponentID) -> CGImage? {
        guard case .laid? = outcome(of: part) else { return nil }
        return pictures[part]
    }

    /// What the window says under the picture: the blank, its sheet, the bends and holes, the scale of the paper.
    public static func summary(of pattern: CADFlatPattern, scale: String) -> String {
        let size = pattern.size
        let blank = "\(CADSheet.written(size.x)) × \(CADSheet.written(size.y)) мм"
        return "Заготовка \(blank) из листа \(CADSheet.written(pattern.thickness)) мм, k = \(CADSheet.written(pattern.k, decimals: 3)). "
            + "Изгибов: \(pattern.bends.count), отверстий: \(pattern.holes.count). Масштаб \(scale)"
    }

    /// Lays `part` flat as the model stands now, with the k chosen. The model is not changed. If the k is changed while the engine
    /// works, its layout is of another question and is dropped.
    public func run(_ part: ComponentID) async {
        guard let builder, busy == nil, let component = store.graph.components[part] else { return }
        let asked = k(of: part)
        busy = part
        forget(part)
        defer { busy = nil }
        let graph = store.graph
        var source: Source?
        var picture: CGImage?
        let outcome: Outcome
        if !(0.0...1.0).contains(asked) {
            outcome = .refused("Коэффициент k — число от 0 до 1")
        } else {
            do {
                source = Source(recipe: try CADPart.engineRecipe(of: part, in: graph, registry: store.registry), name: component.name)
                let pattern = try await builder.flatPattern(part, in: graph, registry: store.registry, k: asked)
                let sheet = try CADSheet(pattern, title: Self.title(of: component.name))
                picture = try sheet.image(width: DrawingModel.pictureWidth)
                outcome = .laid(pattern, sheet)
            } catch {
                outcome = .refused(CADMessage.describe(error))
            }
        }
        guard k(of: part) == asked else { return }
        outcomes[part] = outcome
        laidFrom[part] = source
        pictures[part] = picture
    }

    /// The name a file of `format` is first offered under: the part's own and the word for a layout.
    public func fileName(of part: ComponentID, as format: CADSheet.Format) -> String {
        (store.graph.components[part]?.name ?? "Заготовка") + ", развёртка." + format.rawValue
    }

    /// Writes the layout of `part` to `file`; the save panel has already asked about replacing a file that is there. Nil when it is
    /// written, else why not.
    public func save(_ part: ComponentID, as format: CADSheet.Format, to file: URL) -> String? {
        guard case .laid(_, let sheet)? = outcome(of: part) else { return "Развёртки нет: сначала «Развернуть»" }
        do {
            try sheet.data(as: format).write(to: file, options: .atomic)
            return nil
        } catch let error as CADSheetError {
            return "\(file.lastPathComponent): \(CADMessage.describe(error))"
        } catch {
            return "\(file.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// The title block says the sheet is a flat pattern, as the chat's does.
    private static func title(of name: String) -> String { "\(name), flat pattern" }

    private func forget(_ part: ComponentID) {
        outcomes[part] = nil
        laidFrom[part] = nil
        pictures[part] = nil
    }
}

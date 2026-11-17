import CoreGraphics
import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import Observation

/// A CAD part, or an assembly (a group that holds CAD parts), put on paper as the window asks for it: the sides to draw, the sheet
/// FreeCAD's projection makes of them with a picture of it to look at, and the sheet written as PDF, SVG or DXF. The chat's
/// `cad_drawing` makes the same sheet. The sides are kept for each part while the window is open, not in the project.
@MainActor @Observable
public final class DrawingModel {
    public enum Outcome: Equatable, Sendable {
        case drawn(CADSheet)
        case refused(String)
    }

    /// What a drawing was made of: the solid, or for an assembly each part with its place, name and material, and the name in the title
    /// block. It stands while all of it is what it was; a part moved alone is the same drawing, parts moved against one another are not.
    private enum Source: Equatable {
        case part(CADRecipe, title: String)
        case assembly([CADAssembly.Part], materials: [String?], title: String)
    }

    /// How wide the picture of the sheet is, in pixels: sharp when the inspector is dragged wide.
    public static let pictureWidth = 1400

    private let store: ProjectStore
    private let builder: CADPartBuilder?
    private var chosen: [ComponentID: [CADDrawing.Side]] = [:]
    private var cuts: [ComponentID: CADDrawing.Section] = [:]
    private var explosions: [ComponentID: Explosion] = [:]
    private var outcomes: [ComponentID: Outcome] = [:]
    private var drawnFrom: [ComponentID: Source] = [:]
    /// The pictures go with the outcomes; the window reads one only together with its outcome.
    @ObservationIgnored private var pictures: [ComponentID: CGImage] = [:]
    /// The part being drawn.
    public private(set) var busy: ComponentID?

    /// `builder` is nil where FreeCAD is not installed, and then sides can be chosen and nothing drawn.
    public init(store: ProjectStore, builder: CADPartBuilder?) {
        self.store = store
        self.builder = builder
    }

    public var canRun: Bool { builder != nil }

    /// Whether `id` is a group that holds CAD parts, which the window draws as an assembly.
    public func isAssembly(_ id: ComponentID) -> Bool {
        let graph = store.graph
        return graph.components[id]?.kind == ShapeKinds.group.kind && graph.components.values.contains { $0.parent == id && $0.kind == CADPart.kind }
    }

    /// A side as the window names it.
    public static func title(of side: CADDrawing.Side) -> String {
        switch side {
        case .front: "Спереди"
        case .back: "Сзади"
        case .top: "Сверху"
        case .bottom: "Снизу"
        case .left: "Слева"
        case .right: "Справа"
        case .iso: "Изометрия"
        }
    }

    /// The sides drawn for `part`, in the order of the sheet.
    public func sides(of part: ComponentID) -> [CADDrawing.Side] { chosen[part] ?? CADDrawing.Side.usual }

    /// Draws `side` for `part` or leaves it out; one side always stays, and a side that is cut across takes its section with it.
    /// The drawing of the old choice no longer stands.
    public func toggle(_ side: CADDrawing.Side, of part: ComponentID) {
        var now = Set(sides(of: part))
        if now.contains(side) {
            guard now.count > 1 else { return }
            now.remove(side)
            if cuts[part]?.side == side { cuts[part] = nil }
            if side == .iso { explosions[part] = nil }
        } else {
            now.insert(side)
        }
        chosen[part] = CADDrawing.Side.allCases.filter(now.contains)
        forget(part)
    }

    /// The section asked for `part`: the side that is cut across, and where the plane stands (nil: halfway through the part).
    public func section(of part: ComponentID) -> CADDrawing.Section? { cuts[part] }

    /// Cuts `part` across the line of sight of `side`, which is drawn if it was not; nil takes the section away. The isometric view
    /// looks along no axis and is left as it is. The place of the plane is along the axis of its side, so it stays only while the
    /// side does. The drawing of the old choice no longer stands.
    public func setSection(_ side: CADDrawing.Side?, of part: ComponentID) {
        guard side != .iso else { return }
        if let side {
            if cuts[part]?.side != side { cuts[part] = CADDrawing.Section(side: side) }
            if !sides(of: part).contains(side) { chosen[part] = CADDrawing.Side.allCases.filter(Set(sides(of: part) + [side]).contains) }
        } else {
            cuts[part] = nil
        }
        forget(part)
    }

    /// Puts the plane of the section of `part` `at` mm along its axis, or halfway through the part when nil. Without a section it
    /// does nothing.
    public func setSectionPlace(_ at: Double?, of part: ComponentID) {
        guard cuts[part] != nil else { return }
        cuts[part]?.at = at
        forget(part)
    }

    /// How the isometric view of `part`, an assembly, is pulled apart: along which axis, and how far (nil: it is not).
    public func explosion(of part: ComponentID) -> Explosion? { explosions[part] }

    /// Pulls the isometric view of the assembly `part` apart along `axis`, which is drawn if it was not; nil puts it back. How far stays
    /// when the axis changes; it is 1 at first. A part is not pulled apart. The drawing of the old choice no longer stands.
    public func setExplosion(_ axis: WorldAxis?, of part: ComponentID) {
        guard isAssembly(part) else { return }
        if let axis {
            explosions[part] = Explosion(group: part, axis: axis, factor: explosions[part]?.factor ?? 1)
            if !sides(of: part).contains(.iso) { chosen[part] = CADDrawing.Side.allCases.filter(Set(sides(of: part) + [.iso]).contains) }
        } else {
            explosions[part] = nil
        }
        forget(part)
    }

    /// How far the parts of `part` go: a number above 0, as many times the distance of each from the middle again. Without an
    /// explosion, or for anything else, it does nothing.
    public func setExplosionFactor(_ factor: Double, of part: ComponentID) {
        guard explosions[part] != nil, factor.isFinite, factor > 0 else { return }
        explosions[part]?.factor = factor
        forget(part)
    }

    /// The last drawing of `part`, for as long as its solid and its name are the ones it was made of.
    public func outcome(of part: ComponentID) -> Outcome? {
        guard let outcome = outcomes[part] else { return nil }
        guard let drawn = drawnFrom[part] else { return outcome }
        return (try? source(of: part, in: store.graph)) == drawn ? outcome : nil
    }

    /// The picture of the sheet that `outcome(of:)` holds.
    public func picture(of part: ComponentID) -> CGImage? {
        guard case .drawn? = outcome(of: part) else { return nil }
        return pictures[part]
    }

    /// Draws `part` on its solid as the model stands now, from the sides chosen and cut across as asked. The model is not changed.
    /// If the choice is changed while the engine works, its drawing is of another question and is dropped.
    public func run(_ part: ComponentID) async {
        guard let builder, busy == nil, let component = store.graph.components[part] else { return }
        let asked = sides(of: part), cut = section(of: part), pulled = explosion(of: part)
        busy = part
        forget(part)
        defer { busy = nil }
        let graph = store.graph
        var from: Source?
        var picture: CGImage?
        let outcome: Outcome
        do {
            from = try source(of: part, in: graph)
            let sheet = try CADSheet(
                try await builder.drawing(part, in: graph, registry: store.registry, sides: asked, section: cut, exploded: pulled), title: component.name)
            picture = try sheet.image(width: Self.pictureWidth)
            outcome = .drawn(sheet)
        } catch {
            outcome = .refused(CADMessage.describe(error))
        }
        guard sides(of: part) == asked, section(of: part) == cut, explosion(of: part) == pulled else { return }
        outcomes[part] = outcome
        drawnFrom[part] = from
        pictures[part] = picture
    }

    private func source(of id: ComponentID, in graph: ModelGraph) throws -> Source {
        let title = graph.components[id]?.name
        if graph.components[id]?.kind == ShapeKinds.group.kind {
            let parts = try CADAssembly.read(id, in: graph, registry: store.registry).parts
            return .assembly(parts, materials: parts.map { part in graph.components[part.id].flatMap { (try? CADPart.material(of: $0, in: graph, registry: store.registry)) ?? nil }?.name }, title: title ?? id.raw)
        }
        return .part(try CADPart.engineRecipe(of: id, in: graph, registry: store.registry), title: title ?? id.raw)
    }

    /// The name a file of `format` is first offered under: the part's own.
    public func fileName(of part: ComponentID, as format: CADSheet.Format) -> String {
        (store.graph.components[part]?.name ?? "Чертёж") + "." + format.rawValue
    }

    /// Writes the drawing of `part` to `file`; the save panel has already asked about replacing a file that is there. Nil when it
    /// is written, else why not.
    public func save(_ part: ComponentID, as format: CADSheet.Format, to file: URL) -> String? {
        guard case .drawn(let sheet)? = outcome(of: part) else { return "Чертежа нет: сначала «Начертить»" }
        do {
            try sheet.data(as: format).write(to: file, options: .atomic)
            return nil
        } catch let error as CADSheetError {
            return "\(file.lastPathComponent): \(CADMessage.describe(error))"
        } catch {
            return "\(file.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func forget(_ part: ComponentID) {
        outcomes[part] = nil
        drawnFrom[part] = nil
        pictures[part] = nil
    }
}

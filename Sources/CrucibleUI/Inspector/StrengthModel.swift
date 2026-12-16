import CrucibleCAD
import CrucibleCore
import Foundation
import Observation
import simd

/// What the window asks of a strength study: a material, what holds the part still and what pushes it, set with menus and numbers.
/// The study runs on the part as it stands and the answer is read in words. A study is kept for each part while the window is open,
/// not in the project.
@MainActor @Observable
public final class StrengthModel {
    /// A place on a part that a menu can name: the flat face that looks a way, or every face of the holes and shafts along an axis.
    public enum Place: String, CaseIterable, Identifiable, Sendable {
        case left, right, top, bottom, front, back, holeX, holeY, holeZ

        public var id: String { rawValue }

        public var region: CADRegion {
            switch self {
            case .left: CADRegion(face: "left")
            case .right: CADRegion(face: "right")
            case .top: CADRegion(face: "top")
            case .bottom: CADRegion(face: "bottom")
            case .front: CADRegion(face: "front")
            case .back: CADRegion(face: "back")
            case .holeX: CADRegion(axis: "x")
            case .holeY: CADRegion(axis: "y")
            case .holeZ: CADRegion(axis: "z")
            }
        }

        public var title: String {
            switch self {
            case .left: "Грань слева (−x)"
            case .right: "Грань справа (+x)"
            case .top: "Грань сверху (+z)"
            case .bottom: "Грань снизу (−z)"
            case .front: "Грань спереди (−y)"
            case .back: "Грань сзади (+y)"
            case .holeX: "Отверстие вдоль x"
            case .holeY: "Отверстие вдоль y"
            case .holeZ: "Отверстие вдоль z"
            }
        }
    }

    public struct Support: Equatable, Sendable {
        public var place: Place
    }

    public struct Load: Equatable, Sendable {
        public var place: Place
        public var isPressure = false
        /// Newtons, in the part's own frame.
        public var force: SIMD3<Double>
        /// Megapascals, positive pressing into the face.
        public var pressure = 1.0
    }

    /// What the person has set for one part.
    public struct Draft: Equatable, Sendable {
        /// The name of a material of `CADMaterials`.
        public var material = "steel"
        public var supports = [Support(place: .left)]
        public var loads = [Load(place: .right, force: [0, 0, -100])]

        /// The study this says, or why it cannot be run.
        func study() -> Result<CADStudy, Refusal> {
            guard let material = CADMaterials.named(material) else { return .failure(Refusal(message: "Материал «\(self.material)» неизвестен")) }
            let loads = loads.map { load in
                load.isPressure
                    ? CADLoad(region: load.place.region, pressure: load.pressure)
                    : CADLoad(region: load.place.region, force: [load.force.x, load.force.y, load.force.z])
            }
            var study = CADStudy(material: material, supports: supports.map { $0.place.region }, loads: loads)
            study.plot = true
            return study.problem().map { .failure(Refusal(message: $0)) } ?? .success(study)
        }

        // A control can outlive its row for a moment, a field that commits just as its row is removed; what it says then changes nothing.
        mutating func changeSupport(_ index: Int, _ change: (inout Support) -> Void) {
            if supports.indices.contains(index) { change(&supports[index]) }
        }

        mutating func changeLoad(_ index: Int, _ change: (inout Load) -> Void) {
            if loads.indices.contains(index) { change(&loads[index]) }
        }

        mutating func removeSupport(_ index: Int) {
            if supports.indices.contains(index) { supports.remove(at: index) }
        }

        mutating func removeLoad(_ index: Int) {
            if loads.indices.contains(index) { loads.remove(at: index) }
        }
    }

    /// Why a study cannot be run, in the words of the engine.
    public struct Refusal: Error, Equatable, Sendable {
        public let message: String
    }

    public enum Outcome: Equatable, Sendable {
        case answered(CADStress, material: CADMaterial)
        case refused(String)
    }

    private let store: ProjectStore
    private let builder: CADPartBuilder?
    private var drafts: [ComponentID: Draft] = [:]
    private var outcomes: [ComponentID: Outcome] = [:]
    /// The solid each answer was solved on; an answer that came before the engine was asked has none, it depends on the study alone.
    private var solvedOn: [ComponentID: CADRecipe] = [:]
    /// The part being solved.
    public private(set) var busy: ComponentID?

    /// `builder` is nil where FreeCAD is not installed, and then a study can be set and not run.
    public init(store: ProjectStore, builder: CADPartBuilder?) {
        self.store = store
        self.builder = builder
    }

    public var canRun: Bool { builder != nil }

    /// The study as it was set by hand, or, until then, the example in the material the part is made of.
    public func draft(of part: ComponentID) -> Draft {
        if let draft = drafts[part] { return draft }
        var example = Draft()
        if let material = store.graph.components[part].flatMap({ (try? CADPart.material(of: $0, in: store.graph, registry: store.registry)) ?? nil }) {
            example.material = material.name
        }
        return example
    }

    /// The answer to the last run for `part`, for as long as its study and its solid are the ones it was solved for.
    public func outcome(of part: ComponentID) -> Outcome? {
        guard let outcome = outcomes[part] else { return nil }
        guard let solved = solvedOn[part] else { return outcome }
        return (try? CADPart.engineRecipe(of: part, in: store.graph, registry: store.registry)) == solved ? outcome : nil
    }

    /// Changes the study of `part`; the answer to the old one no longer stands.
    public func update(_ part: ComponentID, _ change: (inout Draft) -> Void) {
        var draft = draft(of: part)
        change(&draft)
        drafts[part] = draft
        outcomes[part] = nil
        solvedOn[part] = nil
    }

    /// Solves the study of `part` on its solid as the model stands now. The model is not changed. If the study is changed while
    /// the solver works, its answer is to another question and is dropped.
    public func run(_ part: ComponentID) async {
        guard let builder, busy == nil else { return }
        let asked = draft(of: part)
        let study: CADStudy
        switch asked.study() {
        case .success(let ready): study = ready
        case .failure(let refusal):
            outcomes[part] = .refused(refusal.message)
            solvedOn[part] = nil
            return
        }
        busy = part
        outcomes[part] = nil
        solvedOn[part] = nil
        defer { busy = nil }
        let graph = store.graph
        let outcome: Outcome
        var recipe: CADRecipe?
        do {
            recipe = try CADPart.engineRecipe(of: part, in: graph, registry: store.registry)
            let stress = try await builder.stress(part, in: graph, registry: store.registry, study: study)
            outcome = .answered(stress, material: study.material)
        } catch {
            outcome = .refused(CADMessage.describe(error))
        }
        guard draft(of: part) == asked else { return }
        outcomes[part] = outcome
        solvedOn[part] = recipe
    }

    /// Fills `plot` with the stress at `field` on the mesh of `part` as the model stands now: an answer is shown only while the solid it
    /// was solved on is the one the part has, so the field and the mesh are of the same part.
    func loadPlot(_ plot: StressPlotModel, of part: ComponentID, field: URL, meshSize: Double) async {
        guard let builder else { return }
        let (graph, registry) = (store.graph, store.registry)
        await plot.load(field: field, maxEdge: Float(meshSize)) { try await builder.build(part, in: graph, registry: registry).stl }
    }

    /// A material as the window names it.
    public nonisolated static func title(of material: String) -> String {
        switch material {
        case "steel": "Сталь"
        case "stainless steel": "Нержавеющая сталь"
        case "aluminium": "Алюминий"
        case "titanium": "Титан"
        case "ABS": "ABS-пластик"
        default: material
        }
    }
}

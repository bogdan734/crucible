import CrucibleCAD
import CrucibleCore
import Foundation
import Observation
import simd

/// What the window asks of a heat study: a material, the faces held at a temperature, the heat let in, the air round the part, and,
/// when something holds it still, the stress its growth makes. The study runs on the part as it stands and the answer is read in
/// words. A study is kept for each part while the window is open, not in the project.
@MainActor @Observable
public final class HeatModel {
    public typealias Place = StrengthModel.Place

    public struct Held: Equatable, Sendable {
        public var place: Place
        /// °C.
        public var celsius: Double
    }

    public struct Inflow: Equatable, Sendable {
        public var place: Place
        /// W; negative takes heat out.
        public var watts: Double
    }

    /// What the person has set for one part.
    public struct Draft: Equatable, Sendable {
        /// The name of a material of `CADMaterials`.
        public var material = "steel"
        public var held = [Held(place: .left, celsius: 100)]
        public var inflows: [Inflow] = []
        /// Air round the faces nothing else holds, lets heat in or cools: the film coefficient, W/(m² K), and the air's temperature, °C.
        public var airOn = true
        public var coefficient = 10.0
        public var ambient = 20.0
        /// W made evenly inside the part; 0 for none.
        public var power = 0.0
        /// Faces that hold the part still, so that the growth it is not let make is stress; none for the temperature alone.
        public var supports: [Place] = []

        /// The study this says, or why it cannot be run.
        func study() -> Result<CADHeatStudy, StrengthModel.Refusal> {
            guard let material = CADMaterials.named(material) else { return .failure(.init(message: "Материал «\(self.material)» неизвестен")) }
            let study = CADHeatStudy(
                material: material, held: held.map { CADHeldTemperature(region: $0.place.region, kelvin: $0.celsius + CADHeatStudy.zeroCelsius) },
                inflows: inflows.map { CADHeatInflow(region: $0.place.region, watts: $0.watts) },
                convection: airOn ? [CADConvection(coefficient: coefficient, ambient: ambient + CADHeatStudy.zeroCelsius)] : [],
                power: power > 0 ? power : nil, supports: supports.map(\.region))
            return study.problem().map { .failure(.init(message: $0)) } ?? .success(study)
        }

        // A control can outlive its row for a moment, a field that commits just as its row is removed; what it says then changes nothing.
        mutating func changeHeld(_ index: Int, _ change: (inout Held) -> Void) {
            if held.indices.contains(index) { change(&held[index]) }
        }

        mutating func changeInflow(_ index: Int, _ change: (inout Inflow) -> Void) {
            if inflows.indices.contains(index) { change(&inflows[index]) }
        }

        mutating func changeSupport(_ index: Int, to place: Place) {
            if supports.indices.contains(index) { supports[index] = place }
        }

        mutating func removeHeld(_ index: Int) {
            if held.indices.contains(index) { held.remove(at: index) }
        }

        mutating func removeInflow(_ index: Int) {
            if inflows.indices.contains(index) { inflows.remove(at: index) }
        }

        mutating func removeSupport(_ index: Int) {
            if supports.indices.contains(index) { supports.remove(at: index) }
        }
    }

    public enum Outcome: Equatable, Sendable {
        case answered(CADHeat, material: CADMaterial)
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

    /// Solves the study of `part` on its solid as the model stands now. The model is not changed. If the study is changed while the
    /// solver works, its answer is to another question and is dropped.
    public func run(_ part: ComponentID) async {
        guard let builder, busy == nil else { return }
        let asked = draft(of: part)
        let study: CADHeatStudy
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
            let heat = try await builder.heat(part, in: graph, registry: store.registry, study: study)
            outcome = .answered(heat, material: study.material)
        } catch {
            outcome = .refused(CADMessage.describe(error))
        }
        guard draft(of: part) == asked else { return }
        outcomes[part] = outcome
        solvedOn[part] = recipe
    }
}

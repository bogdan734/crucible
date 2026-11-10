import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// How the solids of a STEP file become parts of a model; no FreeCAD is needed to work this out.
@Suite struct CADImportPlanTests {
    private let registry = FlowKinds.registry
    private let graph: ModelGraph = {
        var graph = ModelGraph()
        graph = try! graph.applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), registry: FlowKinds.registry).graph
        return graph
    }()

    private func solid(_ name: String, at position: SIMD3<Double> = .zero, turned rotation: SIMD3<Double> = .zero) -> CADImportedSolid {
        CADImportedSolid(
            name: name, pose: CADPose(position: position, rotation: rotation), volume: 1e-6,
            recipe: CADPartRecipe(features: [.imported(CADImportedSolid.step, file: "abc")]))
    }

    private func number(_ key: ParamKey, of id: ComponentID, in graph: ModelGraph) -> Double? {
        if case .number(let value)? = graph.components[id]?.values[key] { value } else { nil }
    }

    @Test func aFileOfOneSolidIsOnePartNamedAfterTheFile() throws {
        let plan = try CADImportPlan(
            [solid("Open CASCADE STEP translator 6.3 9", at: [5, 5, 5], turned: [0, 0, 0.5])], file: "plate", id: nil, name: nil,
            parent: "tunnel", graph: graph, registry: registry)
        #expect(plan.top == "plate" && plan.parts == ["plate"])
        let part = try #require(plan.graph.components["plate"])
        #expect(part.kind == CADPart.kind && part.name == "plate" && part.parent == "tunnel")
        #expect(try CADPart.recipe(of: part).features.map(\.id) == ["body"])
        #expect(number("rz", of: "plate", in: plan.graph) == 0.5, "turned as the file turns it")
        let spot = SIMD3(number("x", of: "plate", in: plan.graph) ?? .nan, number("y", of: "plate", in: plan.graph) ?? .nan, number("z", of: "plate", in: plan.graph) ?? .nan)
        #expect(simd_length(spot - [0, 0, 0.75]) < 1e-12, "where a new part goes, not where the file had it: \(spot)")
        #expect(graph.components["plate"] == nil, "the model it was worked out on is not changed")
    }

    @Test func aFileOfSeveralSolidsIsAGroupWithAPartForEach() throws {
        let plan = try CADImportPlan(
            [solid("block"), solid("pin", at: [0.02, 0.01, 0.005])], file: "unit", id: nil, name: nil, parent: "tunnel", graph: graph,
            registry: registry)
        #expect(plan.top == "unit" && plan.parts == ["block", "pin"])
        #expect(plan.graph.components["unit"]?.kind == ShapeKinds.group.kind && plan.graph.components["unit"]?.parent == "tunnel")
        #expect(plan.parts.allSatisfy { plan.graph.components[$0]?.parent == "unit" && plan.graph.components[$0]?.kind == CADPart.kind })
        let pin = SIMD3(number("x", of: "pin", in: plan.graph) ?? .nan, number("y", of: "pin", in: plan.graph) ?? .nan, number("z", of: "pin", in: plan.graph) ?? .nan)
        #expect(simd_length(pin - [0.02, 0.01, 0.005]) < 1e-12, "a part of a group stands where the file stands it")
    }

    @Test func idsAreNeverTakenAndGivenNamesWin() throws {
        let first = try CADImportPlan([solid("a")], file: "plate", id: nil, name: nil, parent: "tunnel", graph: graph, registry: registry)
        let second = try CADImportPlan([solid("a")], file: "plate", id: nil, name: nil, parent: "tunnel", graph: first.graph, registry: registry)
        #expect(second.top == "plate_2")
        let named = try CADImportPlan([solid("a")], file: "plate", id: "Деталь 1", name: "Плита", parent: "tunnel", graph: graph, registry: registry)
        #expect(named.top == "detal_1" && named.graph.components["detal_1"]?.name == "Плита", "a name in Russian becomes an id a formula can use")
        let odd = try CADImportPlan([solid("a")], file: "!!!", id: nil, name: nil, parent: "tunnel", graph: graph, registry: registry)
        #expect(odd.top == "cad_part1")
    }

    @Test func theCommandDoesWhatTheGraphSays() throws {
        let plan = try CADImportPlan(
            [solid("block"), solid("pin")], file: "unit", id: nil, name: nil, parent: "tunnel", graph: graph, registry: registry)
        #expect(try graph.applying(plan.command, registry: registry).graph == plan.graph, "one batch, so one undo")
    }
}

import Foundation
import Testing

@testable import CrucibleCore

@Suite struct ModelGraphTests {
    let registry = Fixtures.registry

    private func apply(_ graph: ModelGraph, _ command: Command) throws -> Applied {
        try graph.applying(command, registry: registry)
    }

    /// engine -> gearbox on the shaft, engine -> plenum on the intake.
    private func assembled() throws -> ModelGraph {
        var graph = ModelGraph()
        let steps: [Command] = [
            .add(Component(id: "engine", kind: "engine", name: "Engine")),
            .add(Component(id: "gearbox", kind: "gearbox", name: "Gearbox")),
            .add(Component(id: "plenum", kind: "plenum", name: "Plenum")),
            .connect(PortRef("engine", "crank"), PortRef("gearbox", "input")),
            .connect(PortRef("engine", "intake"), PortRef("plenum", "inlet")),
        ]
        for step in steps { graph = try apply(graph, step).graph }
        return graph
    }

    @Test func setThenInverseRestores() throws {
        let before = try assembled()
        let applied = try apply(before, .set("engine", "compressionRatio", .number(12)))
        #expect(applied.graph.value(of: "engine", key: "compressionRatio", registry: registry) == .number(12))
        #expect(try apply(applied.graph, applied.inverse).graph == before)
    }

    @Test func outOfHardRangeThrowsWithAllowed() throws {
        let graph = try assembled()
        #expect(throws: ModelError.outOfRange("engine", "compressionRatio", allowed: 4...20)) {
            try apply(graph, .set("engine", "compressionRatio", .number(25)))
        }
    }

    @Test func outsideTypicalWarns() throws {
        let applied = try apply(try assembled(), .set("engine", "compressionRatio", .number(15)))
        #expect(applied.warnings == [Warning(component: "engine", key: "compressionRatio", typical: 8...13)])
        #expect(applied.graph.value(of: "engine", key: "compressionRatio", registry: registry) == .number(15))
    }

    @Test func unknownChoiceThrowsWithOptions() throws {
        let graph = try assembled()
        #expect(throws: ModelError.unknownChoice("engine", "fuel", options: ["gasoline", "diesel"])) {
            try apply(graph, .set("engine", "fuel", .choice("coal")))
        }
    }

    @Test func wrongTypeAndUnknownParameterThrow() throws {
        let graph = try assembled()
        #expect(throws: ModelError.typeMismatch("engine", "turbo")) {
            try apply(graph, .set("engine", "turbo", .number(1)))
        }
        #expect(throws: ModelError.unknownParameter("engine", "nitro")) {
            try apply(graph, .set("engine", "nitro", .flag(true)))
        }
    }

    @Test func replaceKeepsMatchingKeys() throws {
        var graph = try assembled()
        graph = try apply(graph, .set("engine", "compressionRatio", .number(12))).graph
        graph = try apply(graph, .set("engine", "fuel", .choice("diesel"))).graph

        let rotary = try graph.converting("engine", toKind: "rotary", registry: registry)
        #expect(rotary.values == ["compressionRatio": .number(12), "fuel": .choice("diesel")])

        let applied = try apply(graph, .replace("engine", with: rotary))
        let converted = try #require(applied.graph.components["engine"])
        #expect(converted.kind == "rotary")
        #expect(converted.values["eccentricity"] == .number(0.015))
        #expect(converted.values["bore"] == nil)
        #expect(applied.graph.connections == [Connection(PortRef("engine", "crank"), PortRef("gearbox", "input"))])
        #expect(try apply(applied.graph, applied.inverse).graph == graph)
    }

    @Test func replaceMustKeepIdentity() throws {
        let graph = try assembled()
        let other = Component(id: "other", kind: "rotary", name: "x")
        #expect(throws: ModelError.replacementMismatch("engine")) { try apply(graph, .replace("engine", with: other)) }
    }

    @Test func removeInverseRestoresConnections() throws {
        let before = try assembled()
        let applied = try apply(before, .remove("engine"))
        #expect(applied.graph.components.count == 2)
        #expect(applied.graph.connections.isEmpty)
        #expect(try apply(applied.graph, applied.inverse).graph == before)
    }

    @Test func removingAParentRemovesItsChildren() throws {
        var graph = try assembled()
        graph = try apply(graph, .add(Component(id: "intake", kind: "plenum", name: "Intake", parent: "engine"))).graph
        let applied = try apply(graph, .remove("engine"))
        #expect(applied.graph.components.keys.sorted() == ["gearbox", "plenum"])
        #expect(try apply(applied.graph, applied.inverse).graph == graph)
    }

    @Test func connectKindMismatchThrows() throws {
        let graph = try assembled()
        let bad = Command.connect(PortRef("gearbox", "output"), PortRef("plenum", "inlet"))
        #expect(throws: ModelError.portKindMismatch(PortRef("gearbox", "output"), PortRef("plenum", "inlet"))) {
            try apply(graph, bad)
        }
    }

    @Test func connectionRules() throws {
        let graph = try assembled()
        let crank = PortRef("engine", "crank")
        let input = PortRef("gearbox", "input")
        #expect(throws: ModelError.alreadyConnected(input, crank)) { try apply(graph, .connect(input, crank)) }
        #expect(throws: ModelError.selfConnection(crank)) { try apply(graph, .connect(crank, crank)) }
        #expect(throws: ModelError.unknownPort(PortRef("engine", "exhaust"))) {
            try apply(graph, .connect(crank, PortRef("engine", "exhaust")))
        }
        #expect(throws: ModelError.notConnected(crank, PortRef("gearbox", "output"))) {
            try apply(graph, .disconnect(crank, PortRef("gearbox", "output")))
        }
        let removed = try apply(graph, .disconnect(crank, input))
        #expect(removed.graph.connections.count == 1)
        #expect(try apply(removed.graph, removed.inverse).graph == graph)
    }

    @Test func batchIsAtomic() throws {
        let graph = try assembled()
        let batch = Command.batch([.set("engine", "cylinders", .integer(6)), .set("engine", "cylinders", .integer(99))])
        #expect(throws: ModelError.outOfIntegerRange("engine", "cylinders", allowed: 1...16)) { try apply(graph, batch) }
        #expect(graph.value(of: "engine", key: "cylinders", registry: registry) == .integer(4))
    }

    @Test func batchInverseUndoesEverything() throws {
        let before = try assembled()
        let batch = Command.batch([
            .set("engine", "cylinders", .integer(6)), .set("engine", "turbo", .flag(true)),
            .rename("engine", "Big engine"),
        ])
        let applied = try apply(before, batch)
        #expect(applied.graph.components["engine"]?.name == "Big engine")
        #expect(try apply(applied.graph, applied.inverse).graph == before)
    }

    @Test func addFillsDefaultsAndChecksInput() throws {
        let graph = try apply(ModelGraph(), .add(Component(id: "engine", kind: "engine", name: "E"))).graph
        #expect(graph.components["engine"]?.values.count == 5)
        #expect(graph.value(of: "engine", key: "cylinders", registry: registry) == .integer(4))

        #expect(throws: ModelError.duplicateComponent("engine")) {
            try apply(graph, .add(Component(id: "engine", kind: "engine", name: "E")))
        }
        #expect(throws: ModelError.unknownKind("jet")) {
            try apply(graph, .add(Component(id: "j", kind: "jet", name: "J")))
        }
        #expect(throws: ModelError.unknownParent("ghost")) {
            try apply(graph, .add(Component(id: "p", kind: "plenum", name: "P", parent: "ghost")))
        }
        #expect(throws: ModelError.unknownParameter("e2", "nitro")) {
            try apply(graph, .add(Component(id: "e2", kind: "engine", name: "E", values: ["nitro": .flag(true)])))
        }
    }

    @Test func freshIDFillsGaps() throws {
        var graph = ModelGraph()
        for name in ["part1", "part2", "part3"] {
            graph = try apply(graph, .add(Component(id: ComponentID(name), kind: "plenum", name: name))).graph
        }
        #expect(graph.freshID(prefix: "part") == "part4")
        graph = try apply(graph, .remove("part2")).graph
        #expect(graph.freshID(prefix: "part") == "part2")
        #expect(graph.freshID(prefix: "other") == "other1")
    }

    @Test func unknownComponentThrows() throws {
        let graph = try assembled()
        #expect(throws: ModelError.unknownComponent("ghost")) { try apply(graph, .rename("ghost", "x")) }
        #expect(throws: ModelError.unknownComponent("ghost")) { try apply(graph, .remove("ghost")) }
    }

    /// A plenum with its own `chord` parameter and an engine under it whose bore follows the chord.
    private func wing() throws -> ModelGraph {
        var graph = ModelGraph()
        let steps: [Command] = [
            .add(Component(id: "plenum", kind: "plenum", name: "Wing")),
            .addParameter("plenum", CustomParameter(key: "chord", name: "хорда", unit: "m", value: 0.5)),
            .add(Component(id: "engine", kind: "engine", name: "Spar", parent: "plenum")),
            .setFormula("engine", "bore", Formula("chord * 0,12")),
        ]
        for step in steps { graph = try apply(graph, step).graph }
        return graph
    }

    @Test func formulaFollowsParent() throws {
        var graph = try wing()
        #expect(graph.value(of: "engine", key: "bore", registry: registry) == .number(0.06))
        graph = try apply(graph, .set("plenum", "chord", .number(1))).graph
        #expect(graph.value(of: "engine", key: "bore", registry: registry) == .number(0.12))
        #expect(throws: ModelError.outOfRange("engine", "bore", allowed: 0.01...0.2)) {
            try apply(graph, .set("plenum", "chord", .number(2)))
        }
        #expect(throws: ModelError.formula("engine", "bore", .dimensionMismatch(expected: .length, got: .area))) {
            try apply(graph, .setFormula("engine", "bore", Formula("chord * chord")))
        }
    }

    @Test func cycleRejected() throws {
        var graph = try wing()
        graph = try apply(graph, .addParameter("plenum", CustomParameter(key: "span", name: "размах", unit: "m", value: 2))).graph
        graph = try apply(graph, .setFormula("plenum", "span", Formula("chord * 4"))).graph
        #expect(throws: ModelError.formula("plenum", "chord", .cycle(["plenum.chord", "plenum.span", "plenum.chord"]))) {
            try apply(graph, .setFormula("plenum", "chord", Formula("span / 4")))
        }
    }

    @Test func removingReferencedParameterRejected() throws {
        let graph = try wing()
        #expect(throws: ModelError.formula("engine", "bore", .unknownName("chord"))) {
            try apply(graph, .removeParameter("plenum", "chord"))
        }
        #expect(throws: ModelError.notCustomParameter("engine", "bore")) { try apply(graph, .removeParameter("engine", "bore")) }
        let both = try apply(graph, .batch([.setFormula("engine", "bore", nil), .removeParameter("plenum", "chord")]))
        #expect(both.graph.value(of: "engine", key: "bore", registry: registry) == .number(0.06))
        #expect(try apply(both.graph, both.inverse).graph == graph)
    }

    @Test func setDropsFormulaAndUndoRestoresIt() throws {
        let graph = try wing()
        let applied = try apply(graph, .set("engine", "bore", .number(0.09)))
        #expect(applied.graph.components["engine"]?.formulas.isEmpty == true)
        #expect(applied.graph.value(of: "engine", key: "bore", registry: registry) == .number(0.09))
        #expect(try apply(applied.graph, applied.inverse).graph == graph)
    }

    @Test func customParameterRules() throws {
        let graph = try wing()
        #expect(throws: ModelError.duplicateParameter("plenum", "chord")) {
            try apply(graph, .addParameter("plenum", CustomParameter(key: "chord", name: "x", unit: "m", value: 1)))
        }
        #expect(throws: ModelError.duplicateParameter("engine", "bore")) {
            try apply(graph, .addParameter("engine", CustomParameter(key: "bore", name: "x", unit: "m", value: 1)))
        }
        #expect(throws: ModelError.invalidParameterKey("two words")) {
            try apply(graph, .addParameter("plenum", CustomParameter(key: "two words", name: "x", unit: "m", value: 1)))
        }
        #expect(throws: ModelError.unknownUnit("parsec")) {
            try apply(graph, .addParameter("plenum", CustomParameter(key: "far", name: "x", unit: "parsec", value: 1)))
        }
        #expect(throws: ModelError.formulaNotNumeric("engine", "fuel")) {
            try apply(graph, .setFormula("engine", "fuel", Formula("1")))
        }
    }

    @Test func moveInverseRestores() throws {
        let before = try assembled()
        let applied = try apply(before, .move("gearbox", parent: "engine"))
        #expect(applied.graph.components["gearbox"]?.parent == "engine")
        #expect(try apply(applied.graph, applied.inverse).graph == before)
    }

    @Test func moveIntoOwnSubtreeRejected() throws {
        let graph = try wing()
        #expect(throws: ModelError.cyclicParent("plenum")) { try apply(graph, .move("plenum", parent: "engine")) }
        #expect(throws: ModelError.unknownParent("ghost")) { try apply(graph, .move("engine", parent: "ghost")) }
        #expect(throws: ModelError.formula("engine", "bore", .unknownName("chord"))) {
            try apply(graph, .move("engine", parent: nil))
        }
    }

    @Test func customParameterRoundTrip() throws {
        let graph = try wing()
        let data = try JSONEncoder().encode(graph)
        #expect(try JSONDecoder().decode(ModelGraph.self, from: data) == graph)
        let plain = try JSONEncoder().encode(Component(id: "p", kind: "plenum", name: "P"))
        let text = try #require(String(data: plain, encoding: .utf8))
        #expect(!text.contains("formulas") && !text.contains("custom"))
    }
}

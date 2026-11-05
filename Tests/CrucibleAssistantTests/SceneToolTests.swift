import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite(.serialized) struct SceneToolTests {
    private static func shape(
        _ id: ComponentID, _ kind: String = "box", parent: ComponentID = "tunnel", values: [ParamKey: ParamValue] = [:]
    ) -> Component {
        Component(id: id, kind: kind, name: id.raw, parent: parent, values: values)
    }

    /// A tunnel with the given road, the given shapes in it, and a tool box that can measure.
    private func project(
        road: String = "moving", _ shapes: [Component] = [], cell: (@MainActor (AABB, Fidelity) -> Double?)? = nil
    ) throws -> ToolBox {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба", values: ["road": .choice(road)])), origin: .user)
        for shape in shapes { try store.apply(.add(shape), origin: .user) }
        return ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cell: cell)
    }

    private func scene(_ tools: ToolBox) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "scene", arguments: [:]), turn: UUID()).result
    }

    private func row(_ answer: JSONValue, _ id: String) -> JSONValue? {
        guard case .array(let parts)? = answer["parts"] else { return nil }
        return parts.first { $0["id"]?.string == id }
    }

    private func problems(_ answer: JSONValue, _ code: String) -> [JSONValue] {
        guard case .array(let all)? = answer["problems"] else { return [] }
        return all.filter { $0["code"]?.string == code }
    }

    private func ids(_ problem: JSONValue) -> [String] {
        guard case .array(let parts)? = problem["parts"] else { return [] }
        return parts.compactMap(\.string)
    }

    private func expectVector(_ value: JSONValue?, _ expected: [Double], sourceLocation: SourceLocation = #_sourceLocation) {
        guard case .array(let items)? = value, items.count == 3 else {
            Issue.record("not a vector: \(String(describing: value))", sourceLocation: sourceLocation)
            return
        }
        for axis in 0..<3 {
            #expect(abs((items[axis].number ?? .nan) - expected[axis]) <= 1e-3, "axis \(axis): \(items) vs \(expected)", sourceLocation: sourceLocation)
        }
    }

    @Test func reportsWorldBoxes() async throws {
        let tools = try project([
            Self.shape("body", values: ["x": .number(1), "z": .number(0.5), "sizeX": .number(2), "sizeY": .number(1), "sizeZ": .number(1)]),
            Self.shape("ball", "sphere", parent: "body", values: ["x": .number(2), "radius": .number(0.25)]),
        ])
        let answer = await scene(tools)
        // A part also reaches as far as the parts added to it.
        let body = try #require(row(answer, "body"))
        expectVector(body["min"], [0, -0.5, 0])
        expectVector(body["max"], [3.25, 0.5, 1])
        expectVector(body["size"], [3.25, 1, 1])
        #expect(body["kind"] == "box" && body["parent"] == "tunnel")
        // A part inside another one is measured where it stands in the world, not in its parent's frame.
        let ball = try #require(row(answer, "ball"))
        expectVector(ball["min"], [2.75, -0.25, 0.25])
        expectVector(ball["max"], [3.25, 0.25, 0.75])
        #expect(ball["parent"] == "body")
        let sphere = 4.0 / 3 * .pi * 0.25 * 0.25 * 0.25
        #expect(abs((ball["volume"]?.number ?? 0) - sphere) <= 0.05 * sphere, "\(String(describing: ball["volume"]))")
        // Parents come before their parts.
        guard case .array(let parts)? = answer["parts"] else {
            Issue.record("no parts")
            return
        }
        #expect(parts.compactMap { $0["id"]?.string } == ["body", "ball"])
    }

    @Test func statesAxesAndFloor() async throws {
        let answer = await scene(try project())
        let frame = try #require(answer["frame"]?.string)
        #expect(frame.contains("z = up") && frame.contains("z = 0") && frame.contains("x = along the flow"))
        #expect(answer["floor"]?.string?.contains("moving") == true)
        let free = await scene(try project(road: "none"))
        #expect(free["floor"]?.string?.contains("no floor") == true)
    }

    @Test func flagsACutThatMissesItsParent() async throws {
        let tools = try project([
            Self.shape("block", values: ["z": .number(1), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)]),
            Self.shape("far", parent: "block", values: ["x": .number(5), "mode": .choice("cut")]),
            Self.shape("hole", "cylinder", parent: "block", values: ["radius": .number(0.1), "length": .number(2), "mode": .choice("cut")]),
        ])
        let answer = await scene(tools)
        let missed = problems(answer, "cutMissesParent")
        #expect(missed.count == 1 && ids(missed[0]) == ["far"], "\(missed)")
        #expect(missed.first?["message"]?.string?.contains("far") == true)
        // The hole goes through the block, so it is no problem; and it takes its share of the block's cubic metre.
        let block = try #require(row(answer, "block"))
        let share = 1 - Double.pi * 0.1 * 0.1
        #expect(abs((block["volume"]?.number ?? 0) - share) <= 0.01, "\(String(describing: block["volume"]))")
    }

    @Test func flagsAModeThatHasNothingToApplyTo() async throws {
        let answer = await scene(try project([Self.shape("loose", "cylinder", values: ["z": .number(1), "mode": .choice("cut")])]))
        let found = problems(answer, "modeHasNoParent")
        #expect(found.count == 1 && ids(found[0]) == ["loose"], "\(found)")
        #expect(found.first?["message"]?.string?.contains("solid") == true)
    }

    @Test func flagsAPartBelowTheFloor() async throws {
        let tools = try project([Self.shape("low"), Self.shape("fine", values: ["x": .number(3), "z": .number(0.5)])])
        let found = problems(await scene(tools), "belowFloor")
        #expect(found.count == 1 && ids(found[0]) == ["low"], "\(found)")
        // Without a floor nothing can be below it.
        let free = try project(road: "none", [Self.shape("low")])
        #expect(problems(await scene(free), "belowFloor").isEmpty)
    }

    @Test func flagsAPartWithNothingLeft() async throws {
        let tools = try project([
            Self.shape("block", values: ["z": .number(1)]),
            Self.shape("eraser", parent: "block", values: ["sizeX": .number(3), "sizeY": .number(3), "sizeZ": .number(3), "mode": .choice("cut")]),
        ])
        let found = problems(await scene(tools), "emptyPart")
        #expect(found.count == 1 && ids(found[0]) == ["block"], "\(found)")
    }

    @Test func flagsPartsThinnerThanTheCell() async throws {
        let tools = try project(
            [
                Self.shape("plate", values: ["z": .number(0.5), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(0.002)]),
                Self.shape("slab", values: ["x": .number(3), "z": .number(0.5), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(0.5)]),
            ],
            cell: { _, fidelity in fidelity == .look ? 0.05 : 0.01 })
        let answer = await scene(tools)
        let thin = problems(answer, "thinnerThanCell")
        #expect(thin.count == 1 && ids(thin[0]) == ["plate"], "\(thin)")
        #expect(answer["cell"]?["look"]?.number == 0.05 && answer["cell"]?["reference"]?.number == 0.01)
        // The plate floats above the floor, so only the grid is at fault.
        #expect(problems(answer, "belowFloor").isEmpty)
    }

    @Test func saysSoWhenItCannotMeasure() async throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        let tools = ToolBox(store: store, presets: [], library: nil, runner: nil)
        let answer = await scene(tools)
        #expect(answer["error"]?.string?.contains("not available") == true)
    }

    // MARK: section

    private func section(_ tools: ToolBox, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "section", arguments: arguments), turn: UUID()).result
    }

    private func lines(_ answer: JSONValue) -> [String] {
        guard case .array(let rows)? = answer["rows"] else { return [] }
        return rows.compactMap(\.string)
    }

    @Test func sectionDrawsTheModelWithItsFloor() async throws {
        let tools = try project([Self.shape("block", values: ["z": .number(0.5), "sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1)])])
        let answer = await section(tools, ["plane": "side", "columns": 40])
        let rows = lines(answer)
        #expect(rows.contains { $0.contains("A") } && rows.contains { $0.allSatisfy { $0 == "=" } }, "\(answer)")
        #expect(answer["legend"]?["A"] == "block")
        #expect(answer["axes"]?.string?.contains("x runs to the right") == true && answer["at"]?.string?.contains("y = 0") == true)
        #expect(answer["window"]?["x"] != nil && answer["window"]?["z"] != nil && answer["note"] == nil)
        // With no floor in the tunnel the line is not drawn.
        let free = await section(try project(road: "none", [Self.shape("block", values: ["z": .number(0.5)])]), ["plane": "side"])
        #expect(!lines(free).contains { $0.contains("=") })
    }

    @Test func sectionZoomsOnOnePart() async throws {
        let tools = try project([
            Self.shape("plate", values: ["z": .number(0.5), "sizeX": .number(2), "sizeY": .number(2), "sizeZ": .number(0.2)]),
            Self.shape("bolt", "cylinder", parent: "plate", values: ["radius": .number(0.01), "length": .number(0.1)]),
        ])
        let answer = await section(tools, ["plane": "top", "component": "bolt"])
        #expect(answer["legend"]?["A"] == "bolt" && answer["note"] == nil, "\(answer)")
        guard case .array(let window)? = answer["window"]?["x"], let low = window[0].number, let high = window[1].number else {
            Issue.record("no window")
            return
        }
        #expect(high - low < 0.05)
    }

    @Test func sectionSaysWhereTheModelIsWhenItCutsNothing() async throws {
        let tools = try project([Self.shape("block", values: ["z": .number(0.5)])])
        let answer = await section(tools, ["plane": "side", "at": 10])
        let note = try #require(answer["note"]?.string)
        #expect(note.contains("cuts nothing") && note.contains("y from"), "\(note)")
        #expect(answer["legend"] == [:])
    }

    @Test func sectionRefusesWhatItCannotDraw() async throws {
        let tools = try project([Self.shape("block")])
        #expect(await section(tools, ["plane": "diagonal"])["error"]?.string?.contains("side, top or front") == true)
        #expect(await section(tools, [:])["error"] != nil)
        #expect(await section(tools, ["plane": "side", "component": "nope"])["error"] != nil)
        let bare = try project()
        #expect(await section(bare, ["plane": "side"])["error"]?.string?.contains("nothing to draw") == true)
    }
}

import CrucibleCore
import Foundation
import Testing

@testable import CrucibleStudy

/// A project's runs read as a table for a fast model: the numbers that changed between them against one of their results.
@Suite struct RunDatasetTests {
    /// A fan blowing at `speed`, on or off, over a box of `size`: the kinds of a tiny model.
    private static func registry() throws -> ComponentRegistry {
        var registry = ComponentRegistry()
        try registry.register(ComponentSpec(kind: "fan", names: [.en: "Fan"], parameters: [
            ParameterSpec(
                key: "speed", domain: .number(dimension: .velocity, display: "m/s", hard: 0...100, typical: 0...50), defaultValue: .number(10),
                names: [.en: ["speed"]]),
            ParameterSpec(
                key: "mode", domain: .choice([ChoiceOption(id: "on", names: [.en: ["on"]]), ChoiceOption(id: "off", names: [.en: ["off"]])]),
                defaultValue: .choice("on"), names: [.en: ["mode"]]),
            ParameterSpec(key: "blades", domain: .integer(1...12), defaultValue: .integer(3), names: [.en: ["blades"]]),
        ]))
        try registry.register(ComponentSpec(kind: "box", names: [.en: "Box"], parameters: [
            ParameterSpec(
                key: "size", domain: .number(dimension: .length, display: "m", hard: 0...10, typical: 0...1), defaultValue: .number(0.5),
                names: [.en: ["size"]]),
        ]))
        return registry
    }

    /// A run of the fan over the box at `fidelity`, the values given set and the others at their defaults, that measured `drag` N.
    private static func run(
        label: String = "run", size: Double? = nil, speed: Double? = nil, mode: String? = nil, blades: Int? = nil, drag: Double?,
        fidelity: Fidelity = .look, box: Bool = true
    ) throws -> RunRecord {
        let registry = try registry()
        var fan: [ParamKey: ParamValue] = [:], boxValues: [ParamKey: ParamValue] = [:]
        if let speed { fan["speed"] = .number(speed) }
        if let mode { fan["mode"] = .choice(mode) }
        if let blades { fan["blades"] = .integer(blades) }
        if let size { boxValues["size"] = .number(size) }
        var graph = ModelGraph()
        graph = try graph.applying(.add(Component(id: "fan", kind: "fan", name: "fan", values: fan)), registry: registry).graph
        if box { graph = try graph.applying(.add(Component(id: "box", kind: "box", name: "box", parent: "fan", values: boxValues)), registry: registry).graph }
        let result = RunResult(kind: "fan", fidelity: fidelity, metrics: drag.map { ["drag": Measured($0, "N")] } ?? [:], series: [:])
        return RunRecord(label: label, target: "fan", result: result, model: graph)
    }

    @Test func aBoxsSizeIsTheOneInput() throws {
        // Three runs with the box 0.1, 0.2 and 0.3 m and the fan as it was: one input, the size, against the drag.
        let runs = try [(0.1, 1.0), (0.2, 4.0), (0.3, 9.0)].map { try Self.run(size: $0.0, drag: $0.1) }
        let data = try RunDataset.make(runs, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        #expect(data.inputs.map(\.description) == ["box.size"])
        #expect(data.x == [[0.1], [0.2], [0.3]] && data.y == [1, 4, 9])
    }

    @Test func whatStaysTheSameIsNoInput() throws {
        // The speed set to its default of 10 in one run and left alone in the others is the same speed; size and speed both moving are two
        // inputs, in the order of their paths. Runs that share every number leave nothing to learn from.
        let runs = try [Self.run(size: 0.1, speed: 10, drag: 1), Self.run(size: 0.2, drag: 2), Self.run(size: 0.2, speed: 20, drag: 5)]
        let data = try RunDataset.make(runs, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        #expect(data.inputs.map(\.description) == ["box.size", "fan.speed"])
        #expect(data.x == [[0.1, 10], [0.2, 10], [0.2, 20]])
        let same = try [Self.run(size: 0.1, drag: 1), Self.run(size: 0.1, drag: 1.1)]
        #expect(throws: RunDataset.Failure.self) { try RunDataset.make(same, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry()) }
    }

    @Test func aWholeNumberIsAnInputToo() throws {
        // Three blades, then five: the count is an input as a number.
        let runs = try [Self.run(blades: 3, drag: 1), Self.run(blades: 5, drag: 2)]
        let data = try RunDataset.make(runs, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        #expect(data.inputs.map(\.description) == ["fan.blades"] && data.x == [[3], [5]])
    }

    @Test func theModelAsItIsNowIsReadAsARow() throws {
        // Runs over the box's size; the model now has a box of 0.15 m and all else as it ran: its row is the size. A speed the runs
        // never varied, or a box taken away, the fast model cannot tell about.
        let runs = try [(0.1, 1.0), (0.2, 4.0), (0.3, 9.0)].map { try Self.run(size: $0.0, drag: $0.1) }
        let data = try RunDataset.make(runs, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        #expect(try data.row(of: Self.run(size: 0.15, drag: nil).model, like: runs[0], registry: try Self.registry()) == [0.15])
        #expect {
            try data.row(of: Self.run(size: 0.15, speed: 20, drag: nil).model, like: runs[0], registry: try Self.registry())
        } throws: { error in
            "\(error)".contains("fan.speed has changed since the runs")
        }
        #expect {
            try data.row(of: Self.run(speed: 10, drag: nil, box: false).model, like: runs[0], registry: try Self.registry())
        } throws: { error in
            "\(error)".contains("box has changed since the runs")
        }
    }

    @Test func otherFidelitiesStayApart() throws {
        // A finer run of another size does not join the drafts.
        let runs = try [Self.run(size: 0.1, drag: 1), Self.run(size: 0.2, drag: 4), Self.run(size: 0.3, drag: 7, fidelity: .work)]
        let data = try RunDataset.make(runs, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        #expect(data.x == [[0.1], [0.2]] && data.y == [1, 4])
    }

    @Test func aRunWithoutTheMetricOrWithAnotherChoiceIsRefused() throws {
        // A run that measured no drag is named by its label; a run without the box, or with the fan off where the others had it on, is not
        // of the family, whatever the sizes.
        let missing = try [Self.run(size: 0.1, drag: 1), Self.run(label: "second", size: 0.2, drag: nil)]
        #expect {
            try RunDataset.make(missing, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        } throws: { error in
            "\(error)".contains("second") && "\(error)".contains("drag")
        }
        let boxless = try [Self.run(size: 0.1, drag: 1), Self.run(speed: 20, drag: 0.5, box: false)]
        #expect {
            try RunDataset.make(boxless, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        } throws: { error in
            "\(error)" == "box is not the same in every run"
        }
        let switched = try [Self.run(size: 0.1, mode: "on", drag: 1), Self.run(size: 0.2, mode: "off", drag: 0.5)]
        #expect {
            try RunDataset.make(switched, target: "fan", fidelity: .look, metric: "drag", registry: try Self.registry())
        } throws: { error in
            "\(error)".contains("fan.mode")
        }
    }
}

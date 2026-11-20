import CrucibleCore
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite struct RunToolsTests {
    /// A tunnel with a box in it; the runner gives cd = 1 / (1 + box length) and keeps the run.
    private func project() throws -> (ProjectStore, ToolBox, () -> [Fidelity]) {
        var registry = ShapeKinds.registry
        try registry.register(ComponentSpec(kind: "wind_tunnel", names: [.en: "Tunnel"]))
        let store = ProjectStore(registry: registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "T")), origin: .user)
        try store.apply(.add(Component(id: "body", kind: "box", name: "B", parent: "tunnel")), origin: .user)
        var asked: [Fidelity] = []
        let runner: ToolBox.Runner = { target, fidelity in
            asked.append(fidelity)
            guard case .number(let length)? = store.graph.value(of: "body", key: "sizeX", registry: store.registry) else {
                throw CancellationError()
            }
            let result = RunResult(
                kind: "tunnel", fidelity: fidelity, metrics: ["cd": Measured(1 / (1 + length), "1", uncertainty: 0.01)],
                series: [:])
            let record = RunRecord(label: "run", target: target, result: result, model: store.graph)
            store.record(record)
            return record
        }
        let tools = ToolBox(store: store, presets: [], library: nil, runner: runner)
        return (store, tools, { asked })
    }

    private func call(_ tools: ToolBox, _ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    @Test func runRecordsResult() async throws {
        let (store, tools, asked) = try project()
        let result = await call(tools, "run", [:])
        #expect(result["error"] == nil && result["run"] == 1)
        #expect(result["metrics"]?["cd"]?.string?.hasPrefix("0.5") == true)
        #expect(store.runs.count == 1 && asked() == [.look])
        #expect(await call(tools, "get_run", [:])["metrics"] == result["metrics"])
        #expect(await call(tools, "get_run", ["run": 2])["error"] != nil)
    }

    @Test func anEstimateComesFromTheProjectsRuns() async throws {
        // Ten draft runs over the box's length, 0.5 to 2 m, and one finer: with the box now 1.25 m long the fast model learns from the
        // ten drafts, the fidelity with most runs, and its cd is 1 / 2.25 = 0.444, with how it guessed the runs it did not see. At 3 m,
        // where no run went, or with the box made wider, which no run tried, it refuses.
        let (store, tools, _) = try project()
        for index in 0..<10 {
            try store.apply(.set("body", "sizeX", .number(0.5 + 1.5 * Double(index) / 9)), origin: .user)
            _ = await call(tools, "run", [:])
        }
        _ = await call(tools, "run", ["fidelity": "work"])
        try store.apply(.set("body", "sizeX", .number(1.25)), origin: .user)
        let answer = await call(tools, "estimate", ["metric": "cd"])
        #expect(answer["error"] == nil && answer["runs"] == 10 && answer["fidelity"] == "look", "\(answer)")
        #expect(answer["estimate"]?.string?.hasPrefix("0.444") == true, "\(answer)")
        #expect(answer["unseenError"] != nil && answer["unseenInsideBand"] != nil && answer["inputs"]?["body.sizeX"] == 1.25, "\(answer)")
        try store.apply(.set("body", "sizeX", .number(3)), origin: .user)
        let beyond = await call(tools, "estimate", ["metric": "cd"])
        #expect(beyond["error"]?.string?.contains("the runs went from") == true, "\(beyond)")
        try store.apply(.set("body", "sizeX", .number(1.25)), origin: .user)
        try store.apply(.set("body", "sizeY", .number(2)), origin: .user)
        let wider = await call(tools, "estimate", ["metric": "cd"])
        #expect(wider["error"]?.string?.contains("body.sizeY has changed since the runs") == true, "\(wider)")
    }

    @Test func aRunSaysHowFarItsDragCanBeTrusted() async throws {
        // The lattice's fidelities are drafts whose separated drag runs 2-3 times high; reference is OpenFOAM, with what it
        // measured against tunnels.
        let (_, tools, _) = try project()
        let draft = await call(tools, "run", ["fidelity": "look"])
        #expect(draft["trust"]?.string?.contains("2-3 times") == true && draft["trust"]?.string?.contains("reference") == true, "\(draft)")
        let reference = await call(tools, "run", ["fidelity": "reference"])
        #expect(reference["trust"]?.string?.contains("OpenFOAM") == true && reference["trust"]?.string?.contains("19 %") == true, "\(reference)")
        #expect(reference["trust"]?.string?.contains("Yuge") == true, "the heat's check is told too: \(reference)")
    }

    @Test func compareGivesDeltas() async throws {
        let (_, tools, _) = try project()
        _ = await call(tools, "run", ["fidelity": "work"])
        _ = await call(tools, "set_parameter", ["component": "body", "key": "sizeX", "value": "3 m"])
        _ = await call(tools, "run", ["fidelity": "work"])
        let comparison = await call(tools, "compare_runs", ["a": 1, "b": 2])
        #expect(comparison["metrics"]?["cd"]?["change"]?.string == "-50%")
        guard case .array(let changes)? = comparison["changes"] else {
            Issue.record("no changes in \(comparison)")
            return
        }
        #expect(changes.contains { $0.string?.hasPrefix("body.sizeX") == true })
    }
}

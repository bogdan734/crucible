import CrucibleCore
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite struct OptimizeToolTests {
    /// A tunnel with a box in it whose runs give `drag` of the box as it stands, kept as the window keeps them.
    private func project(drag: @escaping @MainActor (_ length: Double, _ width: Double) -> Double) throws -> (ProjectStore, ToolBox) {
        var registry = ShapeKinds.registry
        try registry.register(ComponentSpec(kind: "wind_tunnel", names: [.en: "Tunnel"]))
        let store = ProjectStore(registry: registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "T")), origin: .user)
        try store.apply(.add(Component(id: "body", kind: "box", name: "B", parent: "tunnel")), origin: .user)
        let runner: ToolBox.Runner = { target, fidelity in
            guard case .number(let length)? = store.graph.value(of: "body", key: "sizeX", registry: store.registry),
                case .number(let width)? = store.graph.value(of: "body", key: "sizeY", registry: store.registry)
            else { throw CancellationError() }
            let result = RunResult(kind: "tunnel", fidelity: fidelity, metrics: ["cd": Measured(drag(length, width), "1")], series: [:])
            let record = RunRecord(label: "run", target: target, result: result, model: store.graph)
            store.record(record)
            return record
        }
        return (store, ToolBox(store: store, presets: [], library: nil, runner: runner))
    }

    private func call(_ tools: ToolBox, _ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ store: ProjectStore, _ key: ParamKey) -> Double {
        guard case .number(let value)? = store.graph.value(of: "body", key: key, registry: store.registry) else { return .nan }
        return value
    }

    private func length(from low: JSONValue, to high: JSONValue) -> JSONValue {
        ["component": "body", "key": "sizeX", "from": low, "to": high]
    }

    @Test func aLengthIsFoundWhereTheDragIsLeastAndSetThere() async throws {
        // The drag of the box is (length − 1.7)² + 0.3: the least, 0.3, at 1.7 m, searched between 0.5 and 3 m in 18 runs, which the
        // project keeps; the box is left at the best found, and `undo` puts it back where it was.
        let (store, tools) = try project { length, _ in (length - 1.7) * (length - 1.7) + 0.3 }
        let before = number(store, "sizeX")
        let answer = await call(tools, "optimize", ["metric": "cd", "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(answer["error"] == nil && answer["runs"] == 18 && store.runs.count == 18, "\(answer)")
        #expect(abs(number(store, "sizeX") - 1.7) < 0.03, "\(number(store, "sizeX")) m")
        #expect(answer["best"]?["body.sizeX"] != nil && answer["metric"]?.string?.hasPrefix("0.3") == true, "\(answer)")
        #expect(await call(tools, "undo", [:])["error"] == nil && number(store, "sizeX") == before)
    }

    @Test func aNumberThatIsBetterBiggerIsSoughtWhenAskedToMaximise() async throws {
        // 1 / (1 + length) falls as the box grows: made as large as it can be, it is largest at the least length, 0.5 m.
        let (store, tools) = try project { length, _ in 1 / (1 + length) }
        let answer = await call(tools, "optimize", ["metric": "cd", "goal": "maximize", "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(answer["error"] == nil && abs(number(store, "sizeX") - 0.5) < 0.02, "\(answer), \(number(store, "sizeX")) m")
    }

    @Test func twoNumbersAreSoughtTogetherAndRangesCanBeWrittenWithUnits() async throws {
        // The drag is (length − 1.5)² + (width − 0.8)² + 0.1 over 50 cm to 3 m and 0.2 to 2 m.
        let (store, tools) = try project { length, width in (length - 1.5) * (length - 1.5) + (width - 0.8) * (width - 0.8) + 0.1 }
        let answer = await call(tools, "optimize", [
            "metric": "cd", "parameters": [length(from: "50 cm", to: "3 m"), ["component": "body", "key": "sizeY", "from": "0.2 m", "to": "2 m"]],
        ])
        #expect(answer["error"] == nil && abs(number(store, "sizeX") - 1.5) < 0.05 && abs(number(store, "sizeY") - 0.8) < 0.05, "\(answer)")
    }

    @Test func theRunsAreKeptForTheFastModelToLearnFrom() async throws {
        // After a search the project's runs differ in the length alone, and the chat's `estimate` learns from them.
        let (store, tools) = try project { length, _ in (length - 1.7) * (length - 1.7) + 0.3 }
        _ = await call(tools, "optimize", ["metric": "cd", "parameters": [length(from: "0.5 m", to: "3 m")]])
        try store.apply(.set("body", "sizeX", .number(1.0)), origin: .user)
        let guess = await call(tools, "estimate", ["metric": "cd"])
        #expect(guess["error"] == nil && guess["runs"] == 18 && guess["estimate"]?.string?.hasPrefix("0.7") == true, "\(guess)")
    }

    @Test func theNumberOfRunsIsKeptWithinTheLimits() async throws {
        let (store, tools) = try project { length, _ in (length - 1.7) * (length - 1.7) + 0.3 }
        _ = await call(tools, "optimize", ["metric": "cd", "runs": 100, "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(store.runs.count <= 40 && store.runs.count >= 30, "\(store.runs.count) runs")
        let (small, smallTools) = try project { length, _ in (length - 1.7) * (length - 1.7) + 0.3 }
        _ = await call(smallTools, "optimize", ["metric": "cd", "runs": 2, "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(small.runs.count >= 8 && small.runs.count <= 9, "\(small.runs.count) runs")
    }

    @Test func aSearchThatCannotBeMadeSaysWhy() async throws {
        let (store, tools) = try project { length, _ in length }
        let start = number(store, "sizeX")
        let missing = await call(tools, "optimize", ["metric": "cd", "parameters": [["component": "body", "key": "nothing", "from": "1 m", "to": "2 m"]]])
        #expect(missing["error"]?.string?.contains("no parameter nothing") == true, "\(missing)")
        let backwards = await call(tools, "optimize", ["metric": "cd", "parameters": [length(from: "3 m", to: "1 m")]])
        #expect(backwards["error"]?.string?.contains("from must be below to") == true, "\(backwards)")
        let unknown = await call(tools, "optimize", ["metric": "lift", "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(unknown["error"]?.string?.contains("lift") == true && unknown["error"]?.string?.contains("cd") == true, "\(unknown)")
        let none = await call(tools, "optimize", ["metric": "cd", "parameters": []])
        #expect(none["error"] != nil, "\(none)")
        #expect(number(store, "sizeX") == start, "a failed search leaves the box where it was")
    }

    @Test func aNumberASearchSetsOnItsOwnCannotBeSearched() async throws {
        // A length that a formula computes is not a number to search; the formula's own numbers are.
        let (store, tools) = try project { length, _ in length }
        try store.apply(.setFormula("body", "sizeX", Formula("body.sizeY * 2")), origin: .user)
        let answer = await call(tools, "optimize", ["metric": "cd", "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(answer["error"]?.string?.contains("set by a formula") == true && store.runs.isEmpty, "\(answer)")
    }

    @Test func everyRunIsAtTheFidelityAskedAndEachIsToldAsItGoes() async throws {
        let (store, tools) = try project { length, _ in (length - 1.7) * (length - 1.7) + 0.3 }
        var said: [String] = []
        tools.onProgress = { said.append($0) }
        let answer = await call(tools, "optimize", ["metric": "cd", "fidelity": "work", "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(store.runs.count == 18 && store.runs.allSatisfy { $0.result.fidelity == .work } && answer["fidelity"] == "work", "\(answer)")
        #expect(said.count == 18 && said.first == "Прогон 1 из 18" && said.last == "Прогон 18 из 18", "\(said)")
        #expect(answer["trust"]?.string?.contains("fast model") == true && answer["trust"]?.string?.contains("2-3 times") == true, "\(answer)")
    }

    @Test func withNoRunnerThereIsNoSearch() async throws {
        let store = ProjectStore(registry: ShapeKinds.registry)
        let tools = ToolBox(store: store, presets: [], library: nil, runner: nil)
        let answer = await call(tools, "optimize", ["metric": "cd", "parameters": [length(from: "0.5 m", to: "3 m")]])
        #expect(answer["error"]?.string?.contains("runs are not available") == true, "\(answer)")
    }
}

import Foundation
import Testing

@testable import CrucibleCore

@MainActor @Suite struct ProjectStoreTests {
    private func storeWithEngine() throws -> ProjectStore {
        let store = ProjectStore(registry: Fixtures.registry)
        try store.apply(.add(Component(id: "engine", kind: "engine", name: "Engine")), origin: .user)
        return store
    }

    private func cylinders(_ store: ProjectStore) -> ParamValue? {
        store.graph.value(of: "engine", key: "cylinders", registry: store.registry)
    }

    @Test func undoRedoRoundTrip() throws {
        let store = try storeWithEngine()
        let base = store.graph
        try store.apply(.set("engine", "cylinders", .integer(6)), origin: .user)
        #expect(cylinders(store) == .integer(6))

        #expect(store.undo())
        #expect(store.graph == base)
        #expect(store.canRedo)

        #expect(store.redo())
        #expect(cylinders(store) == .integer(6))
        #expect(store.undo() && store.undo())
        #expect(store.graph.components.isEmpty)
        #expect(!store.canUndo && !store.undo())
    }

    @Test func newApplyClearsRedo() throws {
        let store = try storeWithEngine()
        try store.apply(.set("engine", "cylinders", .integer(6)), origin: .user)
        store.undo()
        try store.apply(.set("engine", "cylinders", .integer(8)), origin: .user)
        #expect(!store.canRedo && !store.redo())
        #expect(cylinders(store) == .integer(8))
    }

    @Test func journalKeepsOrigin() throws {
        let store = try storeWithEngine()
        let turn = UUID()
        let command = Command.set("engine", "cylinders", .integer(6))
        try store.apply(command, origin: .assistant(turn: turn))
        #expect(store.journal.last?.origin == .assistant(turn: turn))
        #expect(store.journal.last?.command == command)

        store.undo()
        #expect(store.journal.count == 3)
        #expect(store.journal.last?.origin == .user)
        #expect(store.journal.last?.command == .set("engine", "cylinders", .integer(4)))
    }

    @Test func assistantBatchUndoesInOneStep() throws {
        let store = try storeWithEngine()
        let base = store.graph
        let batch = Command.batch([.set("engine", "cylinders", .integer(6)), .set("engine", "turbo", .flag(true))])
        try store.apply(batch, origin: .assistant(turn: UUID()))
        #expect(store.undo())
        #expect(store.graph == base)
    }

    @Test func undoManagerIsFedAndDrivesTheStore() throws {
        let store = try storeWithEngine()
        let manager = UndoManager()
        manager.groupsByEvent = false
        store.undoManager = manager
        let base = store.graph

        manager.beginUndoGrouping()
        try store.apply(.set("engine", "cylinders", .integer(6)), origin: .user)
        manager.endUndoGrouping()
        #expect(manager.canUndo)

        manager.undo()
        #expect(store.graph == base)
        #expect(manager.canRedo)

        manager.redo()
        #expect(cylinders(store) == .integer(6))
    }

    @Test func failedApplyChangesNothing() throws {
        let store = try storeWithEngine()
        let base = store.graph
        let journalCount = store.journal.count
        #expect(throws: ModelError.self) { try store.apply(.set("engine", "cylinders", .integer(99)), origin: .user) }
        #expect(store.graph == base)
        #expect(store.journal.count == journalCount)
        #expect(!store.canRedo)
    }

    @Test func applyReturnsWarnings() throws {
        let store = try storeWithEngine()
        let warnings = try store.apply(.set("engine", "compressionRatio", .number(15)), origin: .user)
        #expect(warnings.map(\.key) == ["compressionRatio"])
    }

    /// A document keeps a copy of the model for its saves: every kind of change tells it, with the whole state.
    @Test func onChangeReportsEveryChange() throws {
        let store = try storeWithEngine()
        var seen: [(graph: ModelGraph, journal: Int, runs: Int)] = []
        store.onChange = { graph, journal, runs in seen.append((graph, journal.count, runs.count)) }
        try store.apply(.set("engine", "cylinders", .integer(6)), origin: .user)
        store.undo()
        let run = RunRecord(label: "r", target: "engine", result: RunResult(kind: "k", fidelity: .look, metrics: [:], series: [:]), model: store.graph)
        store.record(run)
        store.rename(run: run.id, to: "s")
        store.forget(run.id)
        #expect(seen.count == 5)
        #expect(seen.map(\.runs) == [0, 0, 1, 1, 0])
        #expect(seen.map(\.journal) == [2, 3, 3, 3, 3])
        #expect(seen.last?.graph == store.graph)
    }
}

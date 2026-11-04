import Foundation
import Observation

/// The single owner of a project's model. The inspector, the assistant, presets and the CLI all go through `apply`.
@MainActor @Observable
public final class ProjectStore {
    public private(set) var graph: ModelGraph
    public private(set) var journal: [JournalEntry]
    public let registry: ComponentRegistry

    private struct Step {
        let command: Command
        let inverse: Command
    }
    private var undoStack: [Step] = []
    private var redoStack: [Command] = []

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// When set, every change is also registered here, so the document window shows edits and Edit > Undo works.
    /// Undo and redo must then be triggered through this manager, not by calling `undo()` directly.
    public var undoManager: UndoManager?

    public init(registry: ComponentRegistry, graph: ModelGraph = ModelGraph(), journal: [JournalEntry] = []) {
        self.registry = registry
        self.graph = graph
        self.journal = journal
    }

    @discardableResult
    public func apply(_ command: Command, origin: Origin) throws(ModelError) -> [Warning] {
        let applied = try graph.applying(command, registry: registry)
        commit(applied, command: command, origin: origin)
        undoStack.append(Step(command: command, inverse: applied.inverse))
        redoStack.removeAll()
        registerWithUndoManager { $0.undo() }
        return applied.warnings
    }

    @discardableResult
    public func undo() -> Bool {
        guard let step = undoStack.popLast() else { return false }
        commit(replay(step.inverse), command: step.inverse, origin: .user)
        redoStack.append(step.command)
        registerWithUndoManager { $0.redo() }
        return true
    }

    @discardableResult
    public func redo() -> Bool {
        guard let command = redoStack.popLast() else { return false }
        let applied = replay(command)
        commit(applied, command: command, origin: .user)
        undoStack.append(Step(command: command, inverse: applied.inverse))
        registerWithUndoManager { $0.undo() }
        return true
    }

    private func registerWithUndoManager(_ action: @escaping @MainActor (ProjectStore) -> Void) {
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { action(store) }
        }
    }

    /// History commands were valid on exactly this graph, so a failure here is a bug, not user input.
    private func replay(_ command: Command) -> Applied {
        do {
            return try graph.applying(command, registry: registry)
        } catch {
            preconditionFailure("history is out of step with the model: \(error)")
        }
    }

    private func commit(_ applied: Applied, command: Command, origin: Origin) {
        graph = applied.graph
        journal.append(JournalEntry(origin: origin, command: command))
    }
}

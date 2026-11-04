import Foundation

/// Who made a change.
public enum Origin: Codable, Sendable, Equatable {
    case user
    case assistant(turn: UUID)
    case preset(String)
    case cli
}

/// One command that was applied to the model, with the party that asked for it.
/// Undo and redo are journaled too, as the command they applied.
public struct JournalEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    public let origin: Origin
    public let command: Command

    public init(id: UUID = UUID(), date: Date = Date(), origin: Origin, command: Command) {
        self.id = id
        self.date = date
        self.origin = origin
        self.command = command
    }
}

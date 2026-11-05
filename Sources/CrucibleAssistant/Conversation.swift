import Foundation

/// A tool the model may call: its name, what it does, and its arguments as a JSON Schema object.
public struct ToolSpec: Sendable, Equatable {
    public let name: String
    public let description: String
    public let parameters: JSONValue

    public init(name: String, description: String, parameters: JSONValue) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

/// One call the model asked for; `id` pairs it with its result.
public struct ToolCall: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let arguments: JSONValue

    public init(id: String, name: String, arguments: JSONValue) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public enum ChatRole: String, Codable, Sendable {
    case user, assistant, tool
}

/// A user message; an assistant turn with its text and the calls it made; or one tool result (`callID`, `text`).
public struct ChatMessage: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let role: ChatRole
    public var text: String
    public var calls: [ToolCall]
    public let callID: String?

    public init(id: UUID = UUID(), role: ChatRole, text: String, calls: [ToolCall] = [], callID: String? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.calls = calls
        self.callID = callID
    }
}

public struct Conversation: Codable, Sendable, Equatable {
    public var system: String
    public var messages: [ChatMessage]

    public init(system: String, messages: [ChatMessage] = []) {
        self.system = system
        self.messages = messages
    }
}

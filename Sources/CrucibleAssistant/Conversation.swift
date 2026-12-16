import Foundation

/// A tool the model may call: its name, what it does, and its arguments as a JSON Schema object.
public struct ToolSpec: Sendable, Equatable {
    public let name: String
    public let description: String
    public let parameters: JSONValue
    /// The same schema with the names the project has written in as enums (component ids, parameter keys), for an
    /// engine that holds the model to a schema while it writes; nil when the tool has no such argument.
    public let strictParameters: JSONValue?

    public init(name: String, description: String, parameters: JSONValue, strictParameters: JSONValue? = nil) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.strictParameters = strictParameters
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

/// A picture for the model to look at: the bytes of a PNG or a JPEG.
public struct ChatImage: Codable, Sendable, Equatable {
    public let mediaType: String
    public let data: Data

    public init(mediaType: String, data: Data) {
        self.mediaType = mediaType
        self.data = data
    }
}

/// `system` is a note the app adds mid-conversation, such as the project tree after it changed.
public enum ChatRole: String, Codable, Sendable {
    case user, assistant, tool, system
}

/// A user message; an assistant turn with its text and the calls it made; one tool result (`callID`, `text`);
/// or a note from the app.
public struct ChatMessage: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let role: ChatRole
    public var text: String
    /// Pictures that go with the person's words, such as a drawing of a part, shown to the model before them.
    public var images: [ChatImage]
    public var calls: [ToolCall]
    public let callID: String?
    /// The provider's own record of an assistant turn, sent back unchanged: Claude binds its thinking blocks to
    /// the exact history before them.
    public var record: JSONValue?

    public init(
        id: UUID = UUID(), role: ChatRole, text: String, images: [ChatImage] = [], calls: [ToolCall] = [], callID: String? = nil,
        record: JSONValue? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.images = images
        self.calls = calls
        self.callID = callID
        self.record = record
    }
}

/// Only ever appended to: the system prompt stays as it started and changes arrive as `system` notes.
public struct Conversation: Codable, Sendable, Equatable {
    public var system: String
    public var messages: [ChatMessage]

    public init(system: String, messages: [ChatMessage] = []) {
        self.system = system
        self.messages = messages
    }

    /// Some message has a picture, so whoever answers has to be able to look at it.
    public var hasImages: Bool { messages.contains { !$0.images.isEmpty } }
}

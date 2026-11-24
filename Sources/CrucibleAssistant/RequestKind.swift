import Foundation

/// What a request of the person's asks, by how much model it takes: a question to answer, one number or setting to change, parts to
/// build, or a calculation whose values and formulas have to be worked out first.
public enum RequestKind: String, Sendable, CaseIterable {
    case ask, edit1, build, calc

    private static let instruction = """
        Sort the person's message to a CAD and simulation assistant into one kind and answer with that word only: ask (a question or an \
        explanation, nothing to change), edit1 (change one number or setting), build (make or change parts, no calculation needed), calc \
        (values, formulas or unit conversions have to be worked out first).
        """

    /// A sorter that puts the message to `provider`, the cheapest model, as a conversation of its own and reads the first word of its
    /// answer: anything that is none of the four kinds is a build, the middle one, since a ladder climbs when a request is too much for
    /// its start and wastes only a little when it is too little.
    public static func classifier(by provider: any LLMProvider) -> @Sendable (String) async throws -> RequestKind {
        { message in
            var answer = ""
            for try await event in provider.respond(Conversation(system: instruction, messages: [ChatMessage(role: .user, text: message)]), tools: []) {
                if case .text(let words) = event { answer += words }
            }
            let word = answer.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first.map(String.init) ?? ""
            return RequestKind(rawValue: word) ?? .build
        }
    }
}

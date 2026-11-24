import Foundation

/// The step before a calculation: a strong model, without tools, works out the values, formulas and units a request needs, once, and a
/// cheaper model that follows the sheet sets them with the tools.
enum Worksheet {
    private static let instruction = """
        Work out what this request needs before anything is built or changed, as a worksheet: one line for each number or formula, \
        `component.parameter = value unit` or `component.parameter = formula`, with the arithmetic in brackets where there is any, and a \
        line for each assumption you had to make. No tools, no remarks beyond the numbers; another model will set them as written.
        """

    /// The sheet `provider` writes for the conversation as it stands, trimmed; empty when it wrote nothing.
    static func write(for conversation: Conversation, using provider: any LLMProvider) async throws -> String {
        var asked = conversation
        asked.messages.append(ChatMessage(role: .system, text: instruction))
        var sheet = ""
        for try await event in provider.respond(asked, tools: []) {
            if case .text(let words) = event { sheet += words }
        }
        return sheet.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The note that hands the sheet to the model that follows it.
    static func note(_ sheet: String) -> ChatMessage {
        ChatMessage(role: .system, text: "Расчётный лист, посчитанный сильной моделью: поставь его значения и формулы инструментами как есть.\n\(sheet)")
    }
}

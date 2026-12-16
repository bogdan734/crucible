import CrucibleAssistant
import Foundation
import SwiftUI
import Testing

@testable import CrucibleUI

/// Which model answers in the chat: the person's choice in the app, else their `.env`, else Claude; and which tools that model is offered.
@Suite struct ProviderChoiceTests {
    private func defaults(_ values: [String: String] = [:]) -> UserDefaults {
        let name = "crucible-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        for (key, value) in values { defaults.set(value, forKey: key) }
        return defaults
    }

    private func choose(_ values: [String: String] = [:], env: [String: String] = [:]) -> (AssistantProvider, String?) {
        let found = ChatModel.choice(defaults: defaults(values), environment: env, files: [])
        return (found.provider, found.service?.id)
    }

    @Test func theChoiceMadeInTheAppWinsOverTheEnvFileAndNothingChosenFallsToTheEnvThenClaude() {
        #expect(choose(env: [:]) == (.claude, nil))
        #expect(choose(env: ["CRUCIBLE_PROVIDER": "ollama"]) == (.ollama, nil))
        #expect(choose(env: ["CRUCIBLE_PROVIDER": "groq"]) == (.service, "groq"))
        #expect(choose(env: ["CRUCIBLE_PROVIDER": "custom"]) == (.custom, nil) && choose(env: ["CRUCIBLE_PROVIDER": "nonsense"]) == (.claude, nil))
        #expect(choose([AssistantSettings.providerKey: "local"], env: ["CRUCIBLE_PROVIDER": "groq"]) == (.local, nil))
    }

    @Test func whenNothingIsNamedTheFirstKeyTheEnvHoldsDecidesAndClaudeKeepsItsPlaceWhenItsKeyIsThere() {
        #expect(choose(env: ["GROQ_API_KEY": "g"]) == (.service, "groq"))
        #expect(choose(env: ["MISTRAL_API_KEY": "m", "GEMINI_API_KEY": "g"]) == (.service, "gemini"), "the catalog's order")
        #expect(choose(env: ["GROQ_API_KEY": "g", "ANTHROPIC_API_KEY": "a"]) == (.claude, nil))
        #expect(choose(env: ["GROQ_API_KEY": "g", "CRUCIBLE_PROVIDER": "ollama"]) == (.ollama, nil), "what is named wins over what is found")
        #expect(choose([AssistantSettings.providerKey: "claude"], env: ["GROQ_API_KEY": "g"]) == (.claude, nil))
    }

    @Test func aServiceChosenInTheAppIsTheOneInItsSettingAndOwnApiIsItsOwnProvider() {
        let chosen = [AssistantSettings.providerKey: "service", AssistantSettings.serviceKey: "mistral"]
        #expect(choose(chosen, env: ["CRUCIBLE_PROVIDER": "groq"]) == (.service, "mistral"))
        #expect(choose([AssistantSettings.providerKey: "service", AssistantSettings.serviceKey: "custom"]) == (.custom, nil))
        #expect(choose([AssistantSettings.providerKey: "service", AssistantSettings.serviceKey: "gone"]) == (.service, nil))
        #expect(choose([AssistantSettings.providerKey: "service"]) == (.service, "openrouter"), "the service the window shows until another is picked")
    }

    @Test func theToolsOfferedSuitTheModelAndThePersonsOwnWordWins() {
        func profile(_ values: [String: String] = [:], env: [String: String] = [:]) -> ToolProfile {
            ChatModel.toolProfile(defaults: defaults(values), environment: env, files: [])
        }
        #expect(profile() == .all && profile(env: ["CRUCIBLE_PROVIDER": "claude"]) == .all)
        #expect(profile(env: ["CRUCIBLE_PROVIDER": "ollama"]) == .core && profile(env: ["CRUCIBLE_PROVIDER": "local"]) == .core)
        #expect(profile(env: ["CRUCIBLE_PROVIDER": "groq"]) == .core && profile(env: ["CRUCIBLE_PROVIDER": "gemini"]) == .all)
        #expect(profile(env: ["CRUCIBLE_PROVIDER": "ollama", "CRUCIBLE_TOOLS": "all"]) == .all)
        #expect(profile(env: ["CRUCIBLE_PROVIDER": "gemini", "CRUCIBLE_TOOLS": "core"]) == .core)
    }

    @Test func aMissingKeyIsNamedWhereItBelongsAndMissingAddressesAreToo() {
        func message(env: [String: String]) -> String { ChatModel.missingProviderMessage(defaults: defaults(), environment: env, files: []) }
        #expect(message(env: ["CRUCIBLE_PROVIDER": "openrouter"]).contains("OPENROUTER_API_KEY"))
        #expect(message(env: ["CRUCIBLE_PROVIDER": "custom"]).contains("CRUCIBLE_OPENAI_BASE_URL"))
        #expect(message(env: [:]).contains("ANTHROPIC_API_KEY"))
    }

    @Test @MainActor func theSettingsWindowDrawsTheSectionOfFreeAndOwnServicesWithItsButtonForTheEnvFile() throws {
        let image = try hostedSnapshot(AssistantSettings().background(.white), size: CGSize(width: 480, height: 820), name: "assistant-settings")
        #expect(image.darkPixels > 4000, "\(image.darkPixels) dark pixels")
    }
}

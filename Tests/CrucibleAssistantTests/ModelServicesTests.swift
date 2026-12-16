import CrucibleCore
import Foundation
import Testing

@testable import CrucibleAssistant

/// The catalog of free and own services: that each one a person can turn on has its key named in `.env.example`, that the keys cannot
/// be committed, and how a person's `.env` picks the service, the key, the model and the tools.
@Suite struct ModelServicesTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func env(_ text: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "services-\(UUID().uuidString).env")
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    @Test func everyServiceHasItsOwnNameAddressAndKeyAndTheKeysAreNamedInTheExampleFile() throws {
        let example = DotEnv(parsing: try String(contentsOf: Self.root.appending(path: ".env.example"), encoding: .utf8))
        let ids = ModelServices.all.map(\.id), keys = ModelServices.all.compactMap(\.keyName)
        #expect(Set(ids).count == ids.count && Set(keys).count == keys.count && keys.count == ids.count)
        let listed = try String(contentsOf: Self.root.appending(path: ".env.example"), encoding: .utf8)
        for service in ModelServices.all {
            #expect(service.base.scheme == "https" && !service.free.isEmpty && service.signup.hasPrefix("https://"), "\(service.id)")
            if let key = service.keyName {
                #expect(listed.contains("\n\(key)=\n"), "\(service.id): .env.example has no empty line for \(key)")
                #expect(listed.contains(service.signup.replacingOccurrences(of: "https://", with: "")), "\(service.id): its signup address is in the example")
            }
        }
        // The example holds no secret: every setting in it is empty or a plain address.
        for key in example.keys { #expect(!(example[key] ?? "").lowercased().contains("key"), "\(key)") }
        #expect(example["CRUCIBLE_PROVIDER"] == nil && example["OLLAMA_HOST"] == "http://127.0.0.1:11434", "nothing is chosen for the person: the keys they paste decide")
    }

    @Test func theExampleNamesTheProvidersThatTheAppCanTurnOn() throws {
        let listed = try String(contentsOf: Self.root.appending(path: ".env.example"), encoding: .utf8)
        for name in ["ollama", "claude", "hybrid", "local", "custom"] + ModelServices.all.map(\.id) {
            #expect(listed.contains(name), "\(name) is not named in the example")
        }
    }

    @Test func aRealEnvFileCannotBeCommittedAndTheExampleCan() throws {
        let ignore = try String(contentsOf: Self.root.appending(path: ".gitignore"), encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(ignore.contains(".env") && ignore.contains(".env.*") && ignore.contains("!.env.example"), "\(ignore)")
        #expect(ignore.firstIndex(of: ".env.*")! < ignore.firstIndex(of: "!.env.example")!, "the exception comes after the rule it excepts")
    }

    @Test func theTemplateTheAppWritesIsTheExampleFileAndItsFileIsForItsOwnerAlone() throws {
        let example = try String(contentsOf: Self.root.appending(path: ".env.example"), encoding: .utf8)
        #expect(DotEnv.template == example)
        let home = FileManager.default.temporaryDirectory.appending(path: "home-\(UUID().uuidString)")
        let file = try DotEnv.createUserFile(home: home)
        let written = try String(contentsOf: file, encoding: .utf8)
        #expect(file.path.hasSuffix("Library/Application Support/Crucible/.env") && written == example)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        // A file that is there already holds keys: it is left as it is.
        try "OPENROUTER_API_KEY=mine\n".write(to: file, atomically: true, encoding: .utf8)
        try DotEnv.createUserFile(home: home)
        #expect(try String(contentsOf: file, encoding: .utf8) == "OPENROUTER_API_KEY=mine\n")
    }

    @Test func aKeyComesFromTheProcessThenTheFileThenTheKeychainAndAServiceWithoutOneIsNotTurnedOn() throws {
        let openrouter = try #require(ModelServices.named("openrouter"))
        let file = try env("OPENROUTER_API_KEY=from-file\n")
        #expect(ModelServices.key(for: openrouter, environment: ["OPENROUTER_API_KEY": "from-process"], files: [file], keychain: { _ in "k" }) == "from-process")
        #expect(ModelServices.key(for: openrouter, environment: [:], files: [file], keychain: { _ in "from-keychain" }) == "from-file")
        #expect(ModelServices.key(for: openrouter, environment: [:], files: [], keychain: { $0 == "service-openrouter" ? "from-keychain" : nil }) == "from-keychain")
        #expect(ModelServices.provider(for: openrouter, environment: [:], files: [], keychain: { _ in nil }) == nil)
        let provider = try #require(ModelServices.provider(for: openrouter, environment: [:], files: [file], keychain: { _ in nil }))
        #expect(provider.name == "openrouter" && provider.model == "openrouter/free")
    }

    @Test func theModelIsTheServicesOwnSettingThenTheGeneralOneForTheChosenServiceThenItsDefault() throws {
        let groq = try #require(ModelServices.named("groq"))
        #expect(ModelServices.model(for: groq, environment: [:], files: []) == groq.defaultModel)
        let general = try env("CRUCIBLE_PROVIDER=groq\nCRUCIBLE_MODEL=general-model\n")
        #expect(ModelServices.model(for: groq, environment: [:], files: [general]) == "general-model")
        let other = try env("CRUCIBLE_PROVIDER=mistral\nCRUCIBLE_MODEL=general-model\n")
        #expect(ModelServices.model(for: groq, environment: [:], files: [other]) == groq.defaultModel, "the general model is for the service that is chosen")
        #expect(ModelServices.model(for: groq, environment: ["GROQ_MODEL": "own-model"], files: [general]) == "own-model")
    }

    @Test func aPersonsOwnApiNeedsItsAddressAndItsModelAndTakesAKeyIfItHasOne() throws {
        #expect(ModelServices.custom(environment: [:], files: []) == nil)
        #expect(ModelServices.custom(environment: ["CRUCIBLE_OPENAI_BASE_URL": "http://127.0.0.1:1234/v1"], files: []) == nil, "no model")
        let own = try #require(ModelServices.custom(environment: ["CRUCIBLE_OPENAI_BASE_URL": "http://127.0.0.1:1234/v1", "CRUCIBLE_OPENAI_MODEL": "local-m"], files: []))
        #expect(own.name == "custom" && own.model == "local-m")
    }

    @Test func theToolsOfferedAreThePersonsChoiceElseWhatSuitsTheService() throws {
        let groq = try #require(ModelServices.named("groq")), gemini = try #require(ModelServices.named("gemini"))
        #expect(ModelServices.profile(for: groq, environment: [:], files: []) == .core)
        #expect(ModelServices.profile(for: gemini, environment: [:], files: []) == .all)
        #expect(ModelServices.profile(for: nil, environment: [:], files: []) == .all)
        #expect(ModelServices.profile(for: groq, environment: ["CRUCIBLE_TOOLS": "mini"], files: []) == .mini)
        #expect(ModelServices.profile(for: groq, environment: ["CRUCIBLE_TOOLS": "all"], files: []) == .all)
        #expect(ModelServices.profile(for: gemini, environment: ["CRUCIBLE_TOOLS": "nonsense"], files: []) == .all)
    }

    @Test func aListThatPricesItsModelsGivesTheFreeOnesThatTakeToolsAndOtherListsGiveEveryId() {
        // OpenRouter's list (07.12.2026, trimmed): a free model with tools, one without, a paid one, and the router that picks a free one.
        let openrouter = Data("""
            {"data": [
              {"id": "z-ai/glm-5.3:free", "pricing": {"prompt": "0", "completion": "0"}, "supported_parameters": ["tools", "max_tokens"]},
              {"id": "google/lyria-3-clip-preview", "pricing": {"prompt": "0", "completion": "0"}, "supported_parameters": ["max_tokens"]},
              {"id": "openai/gpt-5", "pricing": {"prompt": "0.0000012", "completion": "0.00001"}, "supported_parameters": ["tools"]},
              {"id": "openrouter/free", "pricing": {"prompt": "0", "completion": "0"}, "supported_parameters": ["tools"]}
            ]}
            """.utf8)
        #expect(ModelServices.models(in: openrouter) == ["openrouter/free", "z-ai/glm-5.3:free"])
        let plain = Data("{\"object\": \"list\", \"data\": [{\"id\": \"llama-3.3-70b-versatile\"}, {\"id\": \"gpt-oss-20b\"}]}".utf8)
        #expect(ModelServices.models(in: plain) == ["gpt-oss-20b", "llama-3.3-70b-versatile"])
        #expect(ModelServices.models(in: Data("[{\"name\": \"b\"}, {\"name\": \"a\"}]".utf8)) == ["a", "b"] && ModelServices.models(in: Data("nope".utf8)).isEmpty)
    }
}

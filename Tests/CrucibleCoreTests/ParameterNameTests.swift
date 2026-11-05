import Testing

@testable import CrucibleCore

/// A word a person or a model writes for a parameter finds it: its key spelled loosely, or one of its names.
@Suite struct ParameterNameTests {
    let registry = Fixtures.registry
    let engine = Component(id: "engine", kind: "engine", name: "Engine")

    private func key(_ word: String, of component: Component? = nil, registry: ComponentRegistry? = nil) -> ParamKey? {
        ModelGraph().parameter(named: word, of: component ?? engine, registry: registry ?? self.registry)?.key
    }

    @Test func theKeyItselfWins() {
        #expect(key("compressionRatio") == "compressionRatio" && key("bore") == "bore")
    }

    @Test func aKeySpelledLoosely() {
        #expect(key("compression_ratio") == "compressionRatio" && key("Compression Ratio") == "compressionRatio")
        #expect(key("COMPRESSIONRATIO") == "compressionRatio")
    }

    @Test func aNameInAnyLanguage() {
        #expect(key("степень сжатия") == "compressionRatio" && key("діаметр циліндра") == "bore")
        #expect(key("compression ratio") == "compressionRatio")
    }

    @Test func nothingFitsNothingIsReturned() {
        #expect(key("wheelbase") == nil && key("") == nil)
    }

    @Test func aWordThatTwoParametersShareFindsNone() throws {
        var twins = Fixtures.component("twins", parameters: [Fixtures.number("a"), Fixtures.number("b")])
        twins = ComponentSpec(
            kind: "twins", names: [.en: "twins"],
            parameters: twins.parameters.map {
                ParameterSpec(key: $0.key, domain: $0.domain, defaultValue: $0.defaultValue, names: [.en: ["size"]])
            })
        var registry = ComponentRegistry()
        try registry.register(twins)
        let component = Component(id: "t", kind: "twins", name: "T")
        #expect(key("size", of: component, registry: registry) == nil)
        #expect(key("a", of: component, registry: registry) == "a")
    }
}

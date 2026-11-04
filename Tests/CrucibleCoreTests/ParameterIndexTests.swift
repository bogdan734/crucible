import Testing

@testable import CrucibleCore

@Suite struct ParameterIndexTests {
    private func index() throws -> ParameterIndex {
        let registry = Fixtures.registry
        var graph = ModelGraph()
        for command: Command in [
            .add(Component(id: "engine", kind: "engine", name: "Engine")),
            .add(Component(id: "rear", kind: "engine", name: "Rear engine")),
            .add(Component(id: "gearbox", kind: "gearbox", name: "Gearbox")),
        ] { graph = try graph.applying(command, registry: registry).graph }
        return ParameterIndex(registry: registry, graph: graph)
    }

    private func top(_ query: String, preferring: ComponentID? = nil) throws -> ParamHit? {
        try index().search(query, preferring: preferring).first
    }

    @Test func russianAlias() throws {
        let hit = try top("степень сжатия")
        #expect(hit?.key == "compressionRatio")
    }

    @Test func ukrainianAlias() throws {
        #expect(try top("ступінь стиснення")?.key == "compressionRatio")
        #expect(try top("кількість циліндрів")?.key == "cylinders")
    }

    @Test func englishAlias() throws {
        #expect(try top("compression ratio")?.key == "compressionRatio")
    }

    @Test func typoTolerant() throws {
        #expect(try top("степерь сжатя")?.key == "compressionRatio")
        #expect(try top("compresion ratio")?.key == "compressionRatio")
    }

    @Test func halfTypedWordsMatch() throws {
        #expect(try top("степ сж")?.key == "compressionRatio")
    }

    @Test func prefersSelectedComponent() throws {
        #expect(try top("степень сжатия", preferring: "rear")?.component == "rear")
        #expect(try top("степень сжатия", preferring: "engine")?.component == "engine")
    }

    @Test func componentWordNarrowsTheSearch() throws {
        let hit = try top("коробка передаточное число")
        #expect(hit?.component == "gearbox" && hit?.key == "ratio")
    }

    @Test func nonsenseFindsNothingAndLimitHolds() throws {
        #expect(try index().search("квантовый телепорт").isEmpty)
        #expect(try index().search("").isEmpty)
        #expect(try index().search("число", limit: 2).count <= 2)
    }
}

@Suite struct TextNormalizerTests {
    @Test func foldsCaseDiacriticsAndUkrainianLetters() {
        #expect(TextNormalizer.words("Ёлка і Їжак, ґанок!") == ["елка", "и", "ижак", "ганок"])
    }

    @Test func distanceCountsSwapsAsOneEdit() {
        #expect(TextNormalizer.distance("степерь", "степень") == 1)
        #expect(TextNormalizer.distance("сжтаие", "сжатие") == 1)
        #expect(TextNormalizer.distance("", "abc") == 3)
    }
}

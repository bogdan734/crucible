import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// The stress at the nodes of a solved mesh as the engine leaves it in a file, and the stress at any point of the part by the node
/// nearest to it.
@Suite struct CADStressFieldTests {
    private func file(_ rows: [[Float]]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stress-\(UUID().uuidString).field")
        var data = Data()
        for value in rows.flatMap({ $0 }) { withUnsafeBytes(of: value.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        try data.write(to: url)
        return url
    }

    @Test func aFileOfRowsIsReadAsNodesAndStresses() throws {
        let field = try CADStressField(file: try file([[0, 0, 0, 1.5], [10, 2, -3, 80], [-4, 5, 6.25, 12]]))
        #expect(field.points == [[0, 0, 0], [10, 2, -3], [-4, 5, 6.25]] && field.values == [1.5, 80, 12] && field.maximum == 80)
    }

    @Test func aFileThatIsNotWholeRowsIsRefused() throws {
        let broken = try file([[1, 2, 3, 4], [5, 6, 7, 8]])
        try Data(contentsOf: broken).dropLast(2).write(to: broken)
        #expect(throws: CADError.self) { try CADStressField(file: broken) }
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString).field")
        try Data().write(to: empty)
        #expect(throws: CADError.self) { try CADStressField(file: empty) }
    }

    @Test func aPointTakesTheStressOfTheNodeNearestToIt() {
        let field = CADStressField(points: [[0, 0, 0], [10, 0, 0], [0, 10, 0], [0, 0, 10]], values: [1, 2, 3, 4])
        let found = field.values(at: [[0.4, 0.1, 0], [9, 1, 1], [1, 8, 0.5], [0, 1, 7], [-50, 0, 0], [200, 50, 50]])
        #expect(found == [1, 2, 3, 4, 1, 2], "\(found)")
    }

    @Test func theGridFindsWhatABruteForceFinds() {
        var random = SeededGenerator(seed: 7)
        // A lopsided cloud: a thin sheet with a few strays, so that most cubes are empty and the rings have to widen.
        let nodes: [SIMD3<Float>] = (0..<700).map { _ in [.random(in: 0...100, using: &random), .random(in: 0...100, using: &random), .random(in: 0...2, using: &random)] }
            + (0..<6).map { _ in [.random(in: 0...100, using: &random), .random(in: 0...100, using: &random), .random(in: 40...60, using: &random)] }
        let field = CADStressField(points: nodes, values: (0..<nodes.count).map(Float.init))
        let queries: [SIMD3<Float>] = (0..<300).map { _ in [.random(in: -20...120, using: &random), .random(in: -20...120, using: &random), .random(in: -20...80, using: &random)] }
        let found = field.values(at: queries)
        for (query, value) in zip(queries, found) {
            let best = nodes.indices.min { simd_length_squared(nodes[$0] - query) < simd_length_squared(nodes[$1] - query) }!
            #expect(simd_length(nodes[Int(value)] - query) == simd_length(nodes[best] - query), "\(query)")
        }
    }
}

/// A repeatable run of numbers for a test that wants random points.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

/// A stress study that is asked for its field, solved by FreeCAD and CalculiX: the file holds the stress of every node.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADStressFieldEngineTests {
    @Test func aStudyThatAsksForItsFieldLeavesAFileOfEveryNodeWithTheStressOfTheReply() async throws {
        let engine = CADEngine()
        let recipe = CADRecipe(features: [.box("beam", size: [100, 10, 10])])
        let steel = try #require(CADMaterials.named("steel"))
        var study = CADStudy(material: steel, supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -100])])
        let without = try await engine.stress(recipe, study: study)
        #expect(without.fieldFile == nil)
        study.plot = true
        let stress = try await engine.stress(recipe, study: study)
        let file = try #require(stress.fieldFile)
        let field = try CADStressField(file: file)
        #expect(field.points.count == stress.nodes, "a stress at every node")
        #expect(abs(Double(field.maximum) * 1e6 - stress.maxVonMises) < 1e-5 * stress.maxVonMises, "\(field.maximum) MPa against \(stress.maxVonMises / 1e6)")
        // The nodes lie on and in the beam, in its millimetres.
        let low = field.points.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) }, high = field.points.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) }
        #expect(simd_length(low - [0, 0, 0]) < 1e-3 && simd_length(high - [100, 10, 10]) < 1e-3, "\(low) \(high)")
        await engine.stop()
    }
}

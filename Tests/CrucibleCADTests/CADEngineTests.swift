import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Where the bridge script is found; none of it needs FreeCAD.
@Suite struct CADBridgeLocationTests {
    @Test func anAppFindsTheBridgeInItsResources() throws {
        // `scripts/bundle` puts the module's resource bundle in the app's Resources, which SwiftPM's own lookup does not search.
        let resources = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-resources-\(UUID().uuidString)")
        let bundle = resources.appendingPathComponent("Crucible_CrucibleCAD.bundle")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: resources) }
        #expect(CADEngine.packagedBridge(in: resources) == nil, "nothing is there yet")
        #expect(CADEngine.packagedBridge(in: nil) == nil)
        let script = bundle.appendingPathComponent("cad_bridge.py")
        try Data("print(1)".utf8).write(to: script)
        #expect(CADEngine.packagedBridge(in: resources)?.path == script.path)
    }
}

@Suite(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADEngineTests {
    let plate = CADRecipe(features: [
        .box("plate", size: [40, 20, 10]),
        .cylinder("bore", radius: 4, height: 10, at: [20, 10, 0]),
        .cut("part", base: "plate", tool: "bore"),
    ])

    @Test func boxWithHoleVolumeIsExact() async throws {
        let engine = CADEngine()
        let result = try await engine.run(plate)
        let expected = (40 * 20 * 10 - Double.pi * 16 * 10) / 1e9  // mm³ to m³
        #expect(abs(result.volume - expected) < 1e-14)
        #expect(result.valid)
        #expect(result.faces == 7)
        #expect(result.bounds.size == [0.04, 0.02, 0.01])
        #expect(FileManager.default.fileExists(atPath: result.step.path))
        #expect(FileManager.default.fileExists(atPath: result.stl.path))
        await engine.stop()
    }

    @Test func theBridgeLeavesNoBytecodeInItsBundle() async throws {
        // A signed app bundle must not grow files, and Python writes its bytecode next to the script it imports.
        let script = try #require(CADEngine.bridge)
        let cache = script.deletingLastPathComponent().appendingPathComponent("__pycache__")
        try? FileManager.default.removeItem(at: cache)
        let engine = CADEngine()
        _ = try await engine.run(plate)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        await engine.stop()
    }

    @Test func aBadFeatureNamesItself() async throws {
        let engine = CADEngine()
        let broken = CADRecipe(features: [
            .box("plate", size: [40, 20, 10]),
            .cut("part", base: "plate", tool: "nothing"),
        ])
        await #expect(throws: CADError.self) { try await engine.run(broken) }
        do { _ = try await engine.run(broken) } catch let CADError.feature(index, name, _) {
            #expect(index == 1)
            #expect(name == "part")
        }
        await engine.stop()
    }

    @Test func sameRecipeIsServedFromCache() async throws {
        let engine = CADEngine()
        let first = try await engine.run(plate)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: first.step.path)
        _ = try await engine.run(plate)
        let stamp = try FileManager.default.attributesOfItem(atPath: first.step.path)[.modificationDate] as? Date
        #expect(stamp == Date(timeIntervalSince1970: 0))  // a rebuild would have rewritten the file
        await engine.stop()
    }

    @Test func engineRestartsAfterACrash() async throws {
        let engine = CADEngine()
        _ = try await engine.run(plate)
        await engine.stop()
        try await Task.sleep(for: .milliseconds(500))
        let other = CADRecipe(features: [.box("b", size: [10, 10, 10])])
        let result = try await engine.run(other)
        #expect(abs(result.volume - 1e-6) < 1e-14)
        await engine.stop()
    }

    @Test func theSameRecipeHasTheSameHash() {
        #expect(plate.hash == CADRecipe(features: plate.features).hash)
        #expect(plate.hash != CADRecipe(features: [.box("plate", size: [40, 20, 11])]).hash)
    }
}

import CrucibleGeometry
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

    /// Python lets a second `def` of a name take the place of the first without a word, and every caller of the first then calls the
    /// second: a new helper named as an old one broke the arcs of sketches once.
    @Test func noFunctionOfTheBridgeIsDefinedTwice() throws {
        let path = try #require(CADEngine.bridge, "the bridge is a resource of the module").path
        let script = try String(contentsOfFile: path, encoding: .utf8)
        let names = script.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("def "), let open = line.firstIndex(of: "(") else { return nil }
            return String(line[line.index(line.startIndex, offsetBy: 4)..<open])
        }
        var seen = Set<String>(), twice: [String] = []
        for name in names where !seen.insert(name).inserted { twice.append(name) }
        #expect(!names.isEmpty && twice.isEmpty, "defined more than once: \(twice)")
    }
}

/// The pipe the engine writes FreeCAD's requests into; no FreeCAD.
@Suite struct CADEnginePipeTests {
    @Test func writingWhenFreeCADIsGoneThrowsInsteadOfStoppingTheApp() throws {
        let pipe = try CADEngine.inputPipe()
        try pipe.fileHandleForReading.close()
        // Without its guard the write raises SIGPIPE, which ends the whole process, tests and app alike.
        #expect(throws: (any Error).self) { try pipe.fileHandleForWriting.write(contentsOf: Data("{}\n".utf8)) }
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

    @Test func theEngineSaysWhichRecipesItHasBuilt() async throws {
        let engine = CADEngine()
        let block = CADRecipe(features: [.box("block", size: [7, 8, 9])])
        #expect(await !engine.hasBuilt(block), "nothing is built yet")
        _ = try await engine.run(block)
        #expect(await engine.hasBuilt(block))
        #expect(await !engine.hasBuilt(CADRecipe(features: [.box("block", size: [7, 8, 10])])), "another solid is another build")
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
        // A work folder of its own: files are named by the recipe's hash, so another suite that builds the same recipe at the same
        // time would rewrite the file under the stamp this test sets.
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-cad-cache-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let engine = CADEngine(work: work)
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

    @Test func aCallRightAfterTheEngineStoppedIsAnswered() async throws {
        // No pause between: the call may reach FreeCAD while it is still going, or write to a pipe nobody reads any more.
        let engine = CADEngine()
        for side in [10.0, 11, 12] {
            _ = try await engine.run(CADRecipe(features: [.box("b", size: [.number(side), 10, 10])]))
            await engine.stop()
            let result = try await engine.run(CADRecipe(features: [.box("c", size: [.number(side), 20, 10])]))
            #expect(abs(result.volume - side * 200e-9) < 1e-14, "\(result.volume)")
        }
        await engine.stop()
    }

    @Test func wordThatAnotherEngineDiedLeavesThisOneAlone() async throws {
        // A FreeCAD found gone is replaced at once; its own word that it ended comes later and must not end the new one.
        let engine = CADEngine()
        _ = try await engine.run(plate)
        let pid = try #require(await engine.processIdentifier)
        await engine.died(pid + 100_000)
        #expect(await engine.processIdentifier == pid)
        let result = try await engine.run(CADRecipe(features: [.box("b", size: [10, 10, 10])]))
        #expect(abs(result.volume - 1e-6) < 1e-14)
        #expect(await engine.processIdentifier == pid, "the same FreeCAD answered")
        await engine.stop()
    }

    @Test func theSameRecipeHasTheSameHash() {
        #expect(plate.hash == CADRecipe(features: plate.features).hash)
        #expect(plate.hash != CADRecipe(features: [.box("plate", size: [40, 20, 11])]).hash)
    }
}

/// Each engine runs a FreeCAD of its own, but they name the files they write after what they build and share one folder, so the
/// same part built by several is written by all of them; a file that is already there must never be seen half written.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADEngineSharedFolderTests {
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var set = false
        var isSet: Bool { lock.withLock { set } }
        func raise() { lock.withLock { set = true } }
    }

    @Test func aPartBuiltAgainByOtherEnginesIsNeverSeenHalfWritten() async throws {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-cad-shared-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        let recipe = CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)])
        let first = CADEngine(work: work)
        let built = try await first.run(recipe)
        await first.stop()
        func size(_ file: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? -1 }
        // The same recipe gives the same bytes but for the stamp, which is as long each time.
        let whole = (step: size(built.step), stl: size(built.stl))
        #expect(whole.step > 0 && whole.stl > 0)

        // Engines that start now build the very same part, each writing both files again, while the files are watched.
        let done = Flag()
        let watcher = Task.detached { () -> [String] in
            var seen: [String] = []
            while !done.isSet {
                let now = (step: size(built.step), stl: size(built.stl))
                if now != whole { seen.append("step \(now.step) of \(whole.step), stl \(now.stl) of \(whole.stl)") }
            }
            return seen
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    let engine = CADEngine(work: work)
                    _ = try await engine.run(recipe)
                    await engine.stop()
                }
            }
            try await group.waitForAll()
        }
        done.raise()
        let seen = await watcher.value
        #expect(seen.isEmpty, "\(seen.count) looks found a file half written: \(seen.prefix(3))")
    }
}

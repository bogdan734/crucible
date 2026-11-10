import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// The STEP files that `import` steps read; none of it needs FreeCAD.
@Suite struct CADSourcesTests {
    @Test func theSameBytesAreTheSameFile() {
        let bytes = Data("ISO-10303-21; \(UUID())".utf8)
        let hash = CADSources.shared.add(bytes)
        #expect(hash.count == 64 && hash.allSatisfy(\.isHexDigit))
        #expect(CADSources.shared.add(bytes) == hash)
        #expect(CADSources.shared.data(hash) == bytes)
        #expect(CADSources.shared.data("feedface") == nil)
    }

    @Test func anImportNamesItsFileInTheRecipe() throws {
        let one = CADRecipe(features: [.imported("body", file: "aa")]), two = CADRecipe(features: [.imported("body", file: "bb")])
        #expect(one.hash != two.hash, "another file is another solid")
        #expect(try JSONDecoder().decode(CADRecipe.self, from: JSONEncoder().encode(one)) == one)
        let plain = try JSONEncoder().encode(CADRecipe(features: [.box("a", size: [1, 2, 3])]))
        #expect(!String(decoding: plain, as: UTF8.self).contains("file"), "a recipe without an import is written as it always was")
        #expect(CADPartRecipe(features: [.box("a", size: [1, 2, 3]), .imported("body", file: "aa"), .imported("more", file: "bb")]).files == ["aa", "bb"])
    }
}

/// A STEP file is a solid like any other: a step of a recipe, and the steps after it work on it. The suite waits for
/// `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADImportTests {
    private let engine = CADEngine()

    /// A plate 40 x 20 x 10 mm with a 8 mm hole at (20, 10).
    private static let plate = CADRecipe(features: [
        .box("plate", size: [40, 20, 10]), .cylinder("bore", radius: 4, height: 10, at: [20, 10, 0]), .cut("part", base: "plate", tool: "bore"),
    ])
    private static let pin = CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)])

    private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>, within tolerance: Double = 1e-9) -> Bool { simd_length(a - b) < tolerance }

    /// The STEP file filed as a project files it, and the recipe whose one step reads it.
    private func readBack(_ step: URL) throws -> CADRecipe {
        CADRecipe(features: [.imported("body", file: CADSources.shared.add(try Data(contentsOf: step)))])
    }

    @Test func anImportedSolidBuildsAsTheSolidItCameFrom() async throws {
        let built = try await engine.run(Self.plate)
        let result = try await engine.run(try readBack(built.step))
        #expect(abs(result.volume - built.volume) < 1e-14, "\(result.volume) against \(built.volume)")
        #expect(result.valid && result.faces == built.faces && result.edges == built.edges)
        #expect(close(result.bounds.min, built.bounds.min) && close(result.bounds.max, built.bounds.max))
        #expect(result.triangles > 0 && FileManager.default.fileExists(atPath: result.stl.path), "the wind tunnel gets a mesh of it")
        await engine.stop()
    }

    @Test func laterStepsWorkOnAnImportedSolid() async throws {
        let body = try readBack(try await engine.run(Self.plate).step).features[0]
        let recipe = CADRecipe(features: [
            body, .cylinder("hole", radius: 2, height: 10, at: [5, 5, 0]), .cut("part", base: "body", tool: "hole"),
        ])
        let result = try await engine.run(recipe)
        let expected = (40 * 20 * 10 - Double.pi * 16 * 10 - Double.pi * 4 * 10) / 1e9
        #expect(abs(result.volume - expected) < 1e-14, "\(result.volume) against \(expected)")
        #expect(result.faces == 8, "the plate has two holes now")
        await engine.stop()
    }

    @Test func aFileThatIsNotInTheProjectNamesItsStep() async throws {
        let recipe = CADRecipe(features: [.box("plate", size: [1, 1, 1]), .imported("body", file: "feedface")])
        await #expect(throws: CADError.feature(index: 1, name: "body", message: "its STEP file is not in the project")) { try await engine.run(recipe) }
        await engine.stop()
    }

    @Test func aStepFileIsSplitIntoSolidsEachInItsOwnFrame() async throws {
        let block = try await engine.run(Self.plate), pin = try await engine.run(Self.pin)
        let stands = CADPose(position: [0.02, 0.01, 0.005], rotation: [0.3, 0.2, 0.5])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-split-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("unit.step")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = try await engine.assemble(
            [CADAssemblyPart(name: "block", step: block.step), CADAssemblyPart(name: "pin", step: pin.step, pose: stands)], mates: [], export: file)

        let solids = folder.appendingPathComponent("solids")
        let found = try await engine.inspectSTEP(file, writingSolidsTo: solids)
        #expect(found.map(\.name).sorted() == ["block", "pin"])
        for part in found {
            let original = part.name == "block" ? block : pin
            let alone = try #require(part.file, "\(part.name) is written alone")
            #expect(alone.deletingLastPathComponent().path == solids.path)
            let rebuilt = try await engine.run(try readBack(alone))
            #expect(abs(rebuilt.volume - original.volume) < 1e-9 * original.volume, "\(part.name): \(rebuilt.volume)")
            #expect(close(rebuilt.bounds.min, original.bounds.min) && close(rebuilt.bounds.max, original.bounds.max), "\(part.name) is in its own frame: \(rebuilt.bounds)")
        }
        let moved = try #require(found.first { $0.name == "pin" }).pose
        #expect(close(moved.position, stands.position, within: 1e-6))
        let read = ShapeFrame.rotation(rx: moved.rotation.x, ry: moved.rotation.y, rz: moved.rotation.z)
        let made = ShapeFrame.rotation(rx: stands.rotation.x, ry: stands.rotation.y, rz: stands.rotation.z)
        #expect((0..<3).map { simd_length(read[$0] - made[$0]) }.reduce(0, +) < 1e-6, "the pin is turned as it was")
        #expect(try await engine.inspectSTEP(file).allSatisfy { $0.file == nil }, "nothing is written unless asked")
        await engine.stop()
    }

    @Test func aPartInsideASubAssemblyIsReadWhereTheFileStandsIt() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-nested-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Other CAD programs write an assembly of assemblies: a leaf at (1, 2, 3) inside a group at (0, 50, 0) turned a quarter about z.
        let file = folder.appendingPathComponent("nested.step"), script = folder.appendingPathComponent("nested.py")
        try Data(
            """
            import FreeCAD, Part, Import
            doc = FreeCAD.newDocument("nested")
            outer = doc.addObject("App::Part", "Outer")
            inner = doc.addObject("App::Part", "Inner")
            outer.addObject(inner)
            leaf = doc.addObject("Part::Feature", "Leaf")
            leaf.Label = "leaf"
            leaf.Shape = Part.makeBox(10, 20, 30)
            inner.addObject(leaf)
            inner.Placement = FreeCAD.Placement(FreeCAD.Vector(0, 50, 0), FreeCAD.Rotation(90, 0, 0))
            leaf.Placement = FreeCAD.Placement(FreeCAD.Vector(1, 2, 3), FreeCAD.Rotation())
            doc.recompute()
            Import.export([outer], "\(file.path)")
            """.utf8
        ).write(to: script)
        let writer = Process()
        writer.executableURL = CADEngine.defaultApp.appendingPathComponent("Contents/Resources/bin/freecadcmd")
        writer.arguments = [script.path]
        writer.standardOutput = FileHandle.nullDevice
        writer.standardError = FileHandle.nullDevice
        try writer.run()
        writer.waitUntilExit()
        try #require(FileManager.default.fileExists(atPath: file.path), "FreeCAD wrote the nested file")

        let found = try await engine.inspectSTEP(file)
        let leaf = try #require(found.first, "the groups are not parts")
        #expect(found.count == 1 && leaf.name == "leaf", "\(found.map(\.name))")
        #expect(close(leaf.pose.position, [-0.002, 0.051, 0.003]) && abs(leaf.pose.rotation.z - .pi / 2) < 1e-9, "\(leaf.pose)")
        #expect(close(leaf.bounds.min, [-0.022, 0.051, 0.003]) && close(leaf.bounds.max, [-0.002, 0.061, 0.033]), "\(leaf.bounds)")
        await engine.stop()
    }
}

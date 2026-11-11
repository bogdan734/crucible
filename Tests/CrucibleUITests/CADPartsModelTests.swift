import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleUI

private let engineIsThere = CADEngine.isAvailable()

/// A wind tunnel, a folder to put files in, and the window's parts model over them.
@MainActor private struct Desk {
    static let block = CADRecipe(features: [
        .box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore"),
    ])
    static let pin = CADRecipe(features: [.cylinder("pin", radius: 3, height: 30)])
    static let blockVolume = (40 * 20 * 10 - Double.pi * 3.2 * 3.2 * 10) / 1e9
    static let pinVolume = Double.pi * 3 * 3 * 30 / 1e9

    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()
    let parts: CADPartsModel
    let folder: URL

    init(engine: Bool = true) throws {
        parts = CADPartsModel(store: store, builder: engine ? builder : nil)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// A STEP file written by another program: a block, and a pin 6 mm across standing in its hole.
    func writeUnit() async throws -> URL {
        let engine = CADEngine()
        defer { Task { await engine.stop() } }
        let file = folder.appendingPathComponent("unit.step")
        let parts = [
            CADAssemblyPart(name: "block", step: try await engine.run(Self.block).step),
            CADAssemblyPart(name: "pin", step: try await engine.run(Self.pin).step, pose: CADPose(position: [0.02, 0.01, 0])),
        ]
        _ = try await engine.assemble(parts, mates: [], export: file)
        return file
    }
}

/// What needs no engine: the refusals.
@MainActor @Suite struct CADPartsRefusalTests {
    @Test func withoutTheEngineNothingIsDone() async throws {
        let desk = try Desk(engine: false)
        let before = desk.store.graph
        let file = desk.folder.appendingPathComponent("unit.step")
        #expect(await desk.parts.importSTEP(file, into: nil) == .rejected(CADMessage.noEngine))
        #expect(await desk.parts.exportSTEP("tunnel", to: file) == .rejected(CADMessage.noEngine))
        #expect(await desk.parts.exportSTL("tunnel", to: file) == .rejected(CADMessage.noEngine))
        #expect(await desk.parts.newPart(into: nil) == .rejected(CADMessage.noEngine))
        #expect(desk.store.graph == before)
    }

    @Test func onlyCADPartsAndGroupsOfThemAreWritten() async throws {
        let desk = try Desk()
        let file = desk.folder.appendingPathComponent("tunnel.step")
        #expect(await desk.parts.exportSTEP("tunnel", to: file) == .rejected("«tunnel» — не деталь и не сборка: выберите CAD-деталь или группу деталей"))
        try desk.store.apply(.add(Component(id: "empty", kind: ShapeKinds.group.kind, name: "Пусто", parent: "tunnel")), origin: .user)
        #expect(await desk.parts.exportSTEP("empty", to: file) == .rejected("В группе «empty» нет CAD-деталей"))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func onlyOneCADPartIsWrittenAsAnStl() async throws {
        let desk = try Desk()
        let file = desk.folder.appendingPathComponent("tunnel.stl")
        let said = "в STL уходит одна деталь, а группу деталей записывают как STEP"
        #expect(await desk.parts.exportSTL("tunnel", to: file) == .rejected("«tunnel» — не одна CAD-деталь: \(said)"))
        try desk.store.apply(.add(Component(id: "empty", kind: ShapeKinds.group.kind, name: "Пусто", parent: "tunnel")), origin: .user)
        #expect(await desk.parts.exportSTL("empty", to: file) == .rejected("«empty» — не одна CAD-деталь: \(said)"))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

/// A part made from nothing, built with FreeCAD.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADNewPartTests {
    @Test func aNewPartIsACubeOnTheRoadAndOneUndoTakesItBack() async throws {
        let desk = try Desk()
        let before = desk.store.graph
        #expect(await desk.parts.newPart(into: nil) == .done("cad_part1"))
        let part = try #require(desk.store.graph.components["cad_part1"])
        #expect(part.name == "Деталь CAD 1" && part.parent == "tunnel" && part.values["z"] == .number(0.75))
        #expect(try CADPart.recipe(of: part).features == [.box("body", size: [20, 20, 20])])
        let key = try #require(ShapeKinds.cadPartKey(of: "cad_part1", in: desk.store.graph, registry: desk.store.registry))
        #expect(MeshStore.shared.report(key) != nil, "it is built, so the wind tunnel can use it at once")
        desk.store.undo()
        #expect(desk.store.graph == before)
        await desk.builder.stop()
    }

    @Test func aNewPartInsideAShapeStandsInIt() async throws {
        let desk = try Desk()
        #expect(await desk.parts.newPart(into: nil) == .done("cad_part1"))
        #expect(await desk.parts.newPart(into: "cad_part1") == .done("cad_part2"))
        let second = try #require(desk.store.graph.components["cad_part2"])
        #expect(second.parent == "cad_part1" && second.values["z"] == .number(0), "inside a shape the part starts at its origin: \(second.values)")
        await desk.builder.stop()
    }
}

/// Files read and written by FreeCAD.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADPartsModelTests {
    @Test func aFileOfSeveralSolidsComesInAsAGroupAndOneUndoTakesItBack() async throws {
        let desk = try Desk()
        let file = try await desk.writeUnit()
        let before = desk.store.graph
        let outcome = await desk.parts.importSTEP(file, into: nil)
        #expect(outcome == .done("unit"), "\(outcome)")
        let graph = desk.store.graph
        #expect(graph.components["unit"]?.kind == ShapeKinds.group.kind)
        #expect(["block", "pin"].allSatisfy { graph.components[ComponentID($0)]?.parent == "unit" && graph.components[ComponentID($0)]?.kind == CADPart.kind })
        for id in ["block", "pin"] {
            let key = try #require(ShapeKinds.cadPartKey(of: ComponentID(id), in: graph, registry: desk.store.registry))
            #expect(MeshStore.shared.report(key) != nil, "\(id) has its mesh, so the tunnel can see it")
        }
        desk.store.undo()
        #expect(desk.store.graph == before)
        await desk.builder.stop()
    }

    @Test func aFileThatIsNoSTEPLeavesTheModelAsItWas() async throws {
        let desk = try Desk()
        let junk = desk.folder.appendingPathComponent("junk.step")
        try Data("this is no STEP file".utf8).write(to: junk)
        let before = desk.store.graph, journal = desk.store.journal.count
        guard case .rejected(let why) = await desk.parts.importSTEP(junk, into: nil) else {
            Issue.record("junk was imported")
            return
        }
        #expect(why.hasPrefix("junk.step: "), "\(why)")
        #expect(desk.store.graph == before && desk.store.journal.count == journal)
        await desk.builder.stop()
    }

    @Test func aPartAndAGroupAreWrittenAndReadBack() async throws {
        let desk = try Desk()
        let unit = try await desk.writeUnit()
        #expect(await desk.parts.importSTEP(unit, into: nil) == .done("unit"))

        let one = desk.folder.appendingPathComponent("block.step")
        #expect(await desk.parts.exportSTEP("block", to: one) == .done("block"))
        let engine = CADEngine()
        defer { Task { await engine.stop() } }
        let solid = try #require(try await engine.inspectSTEP(one).first)
        #expect(abs(solid.volume / Desk.blockVolume - 1) < 1e-3, "\(solid.volume)")

        let both = desk.folder.appendingPathComponent("both.step")
        #expect(await desk.parts.exportSTEP("unit", to: both) == .done("unit"))
        #expect(try await engine.inspectSTEP(both).count == 2)
        // A file that is there is replaced: the save panel has asked.
        #expect(await desk.parts.exportSTEP("block", to: both) == .done("block"))
        #expect(try await engine.inspectSTEP(both).count == 1)
        await desk.builder.stop()
    }

    @Test func aPartIsWrittenAsAnStlAndAGroupIsNot() async throws {
        let desk = try Desk()
        let unit = try await desk.writeUnit()
        #expect(await desk.parts.importSTEP(unit, into: nil) == .done("unit"))

        let file = desk.folder.appendingPathComponent("block.stl")
        #expect(await desk.parts.exportSTL("block", to: file) == .done("block"))
        let mesh = try MeshImport.load(file)
        #expect(simd_distance(mesh.bounds.size, SIMD3(40, 20, 10)) < 1e-4, "\(mesh.bounds.size): the block alone, in millimetres")
        let group = desk.folder.appendingPathComponent("unit.stl")
        guard case .rejected = await desk.parts.exportSTL("unit", to: group) else {
            Issue.record("a group was written as an STL")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: group.path))
        await desk.builder.stop()
    }
}

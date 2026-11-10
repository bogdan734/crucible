import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import CryptoKit
import Foundation
import Testing

@testable import CrucibleUI

@Suite struct ProjectDocumentTests {
    /// SwiftUI builds documents on background queues; this crashed the app when it opened a file.
    @Test func canBeCreatedOffTheMainThread() async {
        let document = await Task.detached { ProjectDocument() }.value
        let graph = await MainActor.run { document.store.graph }
        #expect(graph == FlowKinds.starterGraph())
    }

    @Test @MainActor func storeIsBuiltOnceAndSnapshotFollowsIt() throws {
        let document = ProjectDocument()
        let store = document.store
        #expect(document.store === store)

        try store.apply(.set("tunnel", "speed", .number(40)), origin: .user)
        let snapshot = try document.snapshot(contentType: .crucibleProject)
        #expect(snapshot.graph == store.graph)
        #expect(snapshot.journal == store.journal)
    }

    @Test @MainActor func snapshotCanBeTakenFromABackgroundQueue() async throws {
        let document = ProjectDocument()
        try document.store.apply(.set("tunnel", "speed", .number(40)), origin: .user)
        let expected = document.store.graph
        let graph = try await Task.detached { try document.snapshot(contentType: .crucibleProject).graph }.value
        #expect(graph == expected)
    }

    /// A save runs on a background queue while the main thread waits for it to finish, as NSDocument does when the app
    /// quits or a window closes. The snapshot used to ask the main thread for the model, and so the app hung for good.
    @Test @MainActor func snapshotDoesNotWaitForTheMainThreadThatWaitsForIt() throws {
        let document = ProjectDocument()
        try document.store.apply(.set("tunnel", "speed", .number(40)), origin: .user)
        let expected = document.store.graph
        let finished = DispatchSemaphore(value: 0)
        let taken = Taken()
        DispatchQueue.global().async {
            taken.graph = try? document.snapshot(contentType: .crucibleProject).graph
            finished.signal()
        }
        // This thread is the main one: block it, as the save does.
        #expect(finished.wait(timeout: .now() + 5) == .success, "the snapshot waited for the blocked main thread")
        #expect(taken.graph == expected)
    }

    /// The copy the save reads follows every kind of change: a model edit, its undo, a kept run, a renamed run.
    @Test @MainActor func snapshotFollowsEveryChange() throws {
        let document = ProjectDocument()
        let store = document.store
        try store.apply(.set("tunnel", "speed", .number(40)), origin: .user)
        #expect(try document.snapshot(contentType: .crucibleProject).graph == store.graph)
        store.undo()
        #expect(try document.snapshot(contentType: .crucibleProject).graph == FlowKinds.starterGraph())
        let run = RunRecord(
            label: "one", target: "tunnel", result: RunResult(kind: "tunnel", fidelity: .look, metrics: [:], series: [:]),
            model: store.graph)
        store.record(run)
        #expect(try document.snapshot(contentType: .crucibleProject).runs.map(\.label) == ["one"])
        store.rename(run: run.id, to: "two")
        #expect(try document.snapshot(contentType: .crucibleProject).runs.map(\.label) == ["two"])
        store.forget(run.id)
        #expect(try document.snapshot(contentType: .crucibleProject).runs.isEmpty)
    }

    /// A CAD part saves its mesh under the key of its recipe and numbers, and opens it again under the same key, so a
    /// project opens without FreeCAD.
    @Test func aCADPartsMeshTravelsWithTheProject() throws {
        let registry = FlowKinds.registry
        let recipe = "{\"features\":[],\"note\":\"\(UUID())\"}"  // a recipe no other test has built
        var graph = try ModelGraph().applying(
            .add(Component(id: "part", kind: "cad_part", name: "Part", values: ["recipe": .text(recipe)])), registry: registry
        ).graph
        graph = try graph.applying(.addParameter("part", CustomParameter(key: "w", name: "w", unit: "mm", value: 0.04)), registry: registry).graph
        let key = try #require(ShapeKinds.cadPartKey(of: "part", in: graph, registry: registry))
        #expect(MeshStore.shared.report(key) == nil)

        let corners: [[Double]] = [[0, 0, 0], [100, 0, 0], [0, 100, 0], [0, 0, 100]]
        var stl = "solid tetra\n"
        for face in [[0, 2, 1], [0, 1, 3], [0, 3, 2], [1, 2, 3]] {
            stl += "facet normal 0 0 0\nouter loop\n"
            for corner in face { stl += "vertex \(corners[corner][0]) \(corners[corner][1]) \(corners[corner][2])\n" }
            stl += "endloop\nendfacet\n"
        }
        try ProjectDocument.register(assets: ["\(key).stl": Data((stl + "endsolid tetra\n").utf8)])
        #expect(MeshStore.shared.report(key) != nil)
        #expect(MeshStore.shared.volume(key, scale: 0.001, cells: 32) != nil)
        #expect(ProjectDocument.meshFiles(of: graph).keys.contains("\(key).stl"))
    }

    /// An imported part saves the STEP file its step reads, named by the file's hash, and opens it again, so the part builds
    /// from the project alone. A part that imports nothing saves none.
    @Test func aStepFileTravelsWithTheProject() throws {
        let registry = FlowKinds.registry
        let bytes = Data("ISO-10303-21; \(UUID())".utf8)  // a file no other test has kept
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        #expect(CADSources.shared.data(hash) == nil)
        func part(_ id: String, _ features: [CADFeature]) throws -> Component {
            Component(id: ComponentID(id), kind: CADPart.kind, name: id, values: ["recipe": .text(try CADPart.text(of: CADPartRecipe(features: features)))])
        }
        let graph = try ModelGraph().applying(
            .batch([.add(try part("imported", [.imported("body", file: hash)])), .add(try part("drawn", [.box("a", size: [1, 2, 3])]))]),
            registry: registry
        ).graph

        #expect(ProjectDocument.meshFiles(of: graph).keys.filter { $0.hasSuffix(".step") }.isEmpty, "the file is not at hand yet")
        try ProjectDocument.register(assets: ["\(hash).step": bytes])
        #expect(CADSources.shared.data(hash) == bytes)
        let saved = ProjectDocument.meshFiles(of: graph).filter { $0.key.hasSuffix(".step") }
        #expect(saved == ["\(hash).step": bytes], "the imported part's file is saved, and no other")
    }
}

/// What a background queue took, read by the test after the queue has signalled.
private final class Taken: @unchecked Sendable {
    var graph: ModelGraph?
}

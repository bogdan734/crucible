import CrucibleCore
import CrucibleFlow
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
}

/// What a background queue took, read by the test after the queue has signalled.
private final class Taken: @unchecked Sendable {
    var graph: ModelGraph?
}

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
}

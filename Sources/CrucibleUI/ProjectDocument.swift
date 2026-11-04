import CrucibleCore
import CrucibleFlow
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    public static let crucibleProject = UTType(exportedAs: "local.jabko.crucible.project", conformingTo: .package)
}

/// A project on disk: a `.crucible` folder with the model and its journal.
///
/// SwiftUI creates documents on background queues, also when it opens a file, so this class holds only plain
/// values until the main actor asks for `store`, which is built on first use.
public final class ProjectDocument: ReferenceFileDocument, @unchecked Sendable {
    public struct Snapshot: Sendable {
        public let graph: ModelGraph
        public let journal: [JournalEntry]
    }

    public static var readableContentTypes: [UTType] { [.crucibleProject] }

    private let initial: Snapshot
    @MainActor private var cachedStore: ProjectStore?

    public init() {
        initial = Snapshot(graph: FlowKinds.starterGraph(), journal: [])
    }

    public required init(configuration: ReadConfiguration) throws {
        let (graph, journal) = try ProjectPackage.read(configuration.file)
        do throws(ModelError) {
            try graph.checkFormulas(registry: FlowKinds.registry)
        } catch {
            throw DocumentError.corrupt("formula: \(error)")
        }
        initial = Snapshot(graph: graph, journal: journal)
    }

    @MainActor public var store: ProjectStore {
        if let cachedStore { return cachedStore }
        let store = ProjectStore(registry: FlowKinds.registry, graph: initial.graph, journal: initial.journal)
        cachedStore = store
        return store
    }

    public func snapshot(contentType: UTType) throws -> Snapshot {
        onMainActor { Snapshot(graph: self.store.graph, journal: self.store.journal) }
    }

    public func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> FileWrapper {
        try ProjectPackage.write(snapshot.graph, snapshot.journal)
    }

    private func onMainActor<T: Sendable>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }
}

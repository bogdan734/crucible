import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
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
        public let runs: [RunRecord]
    }

    public static var readableContentTypes: [UTType] { [.crucibleProject] }

    private let initial: Snapshot
    @MainActor private var cachedStore: ProjectStore?

    public init() {
        initial = Snapshot(graph: FlowKinds.starterGraph(), journal: [], runs: [])
    }

    public required init(configuration: ReadConfiguration) throws {
        let contents = try ProjectPackage.read(configuration.file)
        for (name, data) in contents.assets { _ = try MeshStore.shared.add(data: data, name: name) }
        do throws(ModelError) {
            try contents.graph.checkFormulas(registry: FlowKinds.registry)
        } catch {
            throw DocumentError.corrupt("formula: \(error)")
        }
        initial = Snapshot(graph: contents.graph, journal: contents.journal, runs: contents.runs)
    }

    @MainActor public var store: ProjectStore {
        if let cachedStore { return cachedStore }
        let store = ProjectStore(registry: FlowKinds.registry, graph: initial.graph, journal: initial.journal, runs: initial.runs)
        cachedStore = store
        return store
    }

    public func snapshot(contentType: UTType) throws -> Snapshot {
        onMainActor { Snapshot(graph: self.store.graph, journal: self.store.journal, runs: self.store.runs) }
    }

    public func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> FileWrapper {
        try ProjectPackage.write(snapshot.graph, snapshot.journal, runs: snapshot.runs, assets: Self.meshFiles(of: snapshot.graph))
    }

    /// The imported mesh files the model uses, named `<hash>.<extension>`.
    static func meshFiles(of graph: ModelGraph) -> [String: Data] {
        var files: [String: Data] = [:]
        for component in graph.components.values where component.kind == "mesh" {
            guard case .text(let hash) = component.values["asset"], let file = MeshStore.shared.file(hash) else { continue }
            files["\(hash).\((file.name as NSString).pathExtension.lowercased())"] = file.data
        }
        return files
    }

    private func onMainActor<T: Sendable>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(body) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
    }
}

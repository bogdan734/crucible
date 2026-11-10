import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import os

extension UTType {
    public static let crucibleProject = UTType(exportedAs: "local.jabko.crucible.project", conformingTo: .package)
}

/// A project on disk: a `.crucible` folder with the model and its journal.
///
/// SwiftUI creates documents on background queues, also when it opens a file, so this class holds only plain
/// values until the main actor asks for `store`, which is built on first use.
///
/// A save runs on a background queue while the main thread waits for it (when the app quits or a window closes), so the
/// snapshot must never ask the main thread for anything: it did, and the app hung for good. The document keeps a copy of
/// what a save needs, which the store refreshes on the main thread after each change.
public final class ProjectDocument: ReferenceFileDocument, @unchecked Sendable {
    public struct Snapshot: Sendable {
        public let graph: ModelGraph
        public let journal: [JournalEntry]
        public let runs: [RunRecord]
    }

    public static var readableContentTypes: [UTType] { [.crucibleProject] }

    private let initial: Snapshot
    private let current: OSAllocatedUnfairLock<Snapshot>
    @MainActor private var cachedStore: ProjectStore?

    public init() {
        initial = Snapshot(graph: FlowKinds.starterGraph(), journal: [], runs: [])
        current = OSAllocatedUnfairLock(initialState: initial)
    }

    public required init(configuration: ReadConfiguration) throws {
        let contents = try ProjectPackage.read(configuration.file)
        try Self.register(assets: contents.assets)
        do throws(ModelError) {
            try contents.graph.checkFormulas(registry: FlowKinds.registry)
        } catch {
            throw DocumentError.corrupt("formula: \(error)")
        }
        initial = Snapshot(graph: contents.graph, journal: contents.journal, runs: contents.runs)
        current = OSAllocatedUnfairLock(initialState: initial)
    }

    @MainActor public var store: ProjectStore {
        if let cachedStore { return cachedStore }
        let store = ProjectStore(registry: FlowKinds.registry, graph: initial.graph, journal: initial.journal, runs: initial.runs)
        let current = current
        store.onChange = { graph, journal, runs in
            current.withLock { $0 = Snapshot(graph: graph, journal: journal, runs: runs) }
        }
        cachedStore = store
        return store
    }

    public func snapshot(contentType: UTType) throws -> Snapshot {
        current.withLock { $0 }
    }

    public func fileWrapper(snapshot: Snapshot, configuration: WriteConfiguration) throws -> FileWrapper {
        try ProjectPackage.write(snapshot.graph, snapshot.journal, runs: snapshot.runs, assets: Self.meshFiles(of: snapshot.graph))
    }

    /// Puts a package's files in the shared stores: the STEP files that imported parts read, and the meshes. A CAD part's mesh
    /// is named by its recipe's key, not by its content.
    static func register(assets: [String: Data]) throws {
        for (name, data) in assets {
            if (name as NSString).pathExtension.lowercased() == "step" {
                CADSources.shared.add(data)
                continue
            }
            let hash = try MeshStore.shared.add(data: data, name: name)
            let stem = (name as NSString).deletingPathExtension
            if stem != hash { MeshStore.shared.alias(stem, to: hash) }
        }
    }

    /// The files the model uses, named `<hash>.<extension>`: imported meshes by their content, CAD parts by their recipe's key,
    /// and the STEP files that imported CAD parts read, by their content.
    static func meshFiles(of graph: ModelGraph) -> [String: Data] {
        var files: [String: Data] = [:]
        for component in graph.components.values {
            let name: String
            switch component.kind {
            case "mesh":
                guard case .text(let hash) = component.values["asset"] else { continue }
                name = hash
            case "cad_part":
                guard let key = ShapeKinds.cadPartKey(of: component.id, in: graph, registry: FlowKinds.registry) else { continue }
                name = key
            default: continue
            }
            guard let file = MeshStore.shared.file(name) else { continue }
            files["\(name).\((file.name as NSString).pathExtension.lowercased())"] = file.data
        }
        for component in graph.components.values where component.kind == CADPart.kind {
            for hash in (try? CADPart.recipe(of: component))?.files ?? [] {
                if let data = CADSources.shared.data(hash) { files["\(hash).step"] = data }
            }
        }
        return files
    }
}

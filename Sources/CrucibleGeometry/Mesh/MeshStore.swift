import CryptoKit
import Foundation

/// Imported mesh files by content hash, shared by every window: the bytes (so projects can save them), the mesh,
/// and the distance volumes built from it.
public final class MeshStore: @unchecked Sendable {
    public static let shared = MeshStore()

    public struct File: Sendable, Equatable {
        public let name: String
        public let data: Data
    }

    private struct VolumeKey: Hashable {
        let hash: String
        let scale: Float
        let cells: Int
    }

    private let lock = NSLock()
    private var files: [String: File] = [:]
    private var meshes: [String: TriangleMesh] = [:]
    private var volumes: [VolumeKey: SDFVolume] = [:]
    private var aliases: [String: String] = [:]

    /// Reads the file once and returns its hash; the same bytes give the same hash.
    public func add(data: Data, name: String) throws(MeshError) -> String {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if lock.withLock({ meshes[hash] }) != nil { return hash }
        // A folder of its own: windows add the same bytes at once, and a shared folder lets one call rewrite or remove the file another is reading.
        let folder = FileManager.default.temporaryDirectory.appending(path: "crucible-mesh-\(UUID().uuidString)")
        let url = folder.appending(path: "mesh." + ((name as NSString).pathExtension.lowercased()))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url)
        } catch {
            throw .unreadable(name)
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        let mesh = try MeshImport.load(url)
        lock.withLock {
            files[hash] = File(name: name, data: data)
            meshes[hash] = mesh
        }
        return hash
    }

    /// Lets `key` stand for a mesh already added: a CAD part is known by its recipe, not by the bytes FreeCAD wrote.
    public func alias(_ key: String, to hash: String) { lock.withLock { aliases[key] = hash } }

    public func file(_ hash: String) -> File? { lock.withLock { files[aliases[hash] ?? hash] } }

    public func report(_ hash: String) -> MeshReport? { lock.withLock { meshes[aliases[hash] ?? hash] }?.report() }

    /// The volume of the mesh scaled to metres with `cells` across its longest side; nil for an unknown hash.
    public func volume(_ name: String, scale: Float, cells: Int) -> SDFVolume? {
        let hash = lock.withLock { aliases[name] ?? name }
        let key = VolumeKey(hash: hash, scale: scale, cells: cells)
        if let cached = lock.withLock({ volumes[key] }) { return cached }
        guard let mesh = lock.withLock({ meshes[hash] }) else { return nil }
        let volume = SDFVolume.build(mesh.welded().scaled(by: scale), cells: cells)
        lock.withLock { volumes[key] = volume }
        return volume
    }
}

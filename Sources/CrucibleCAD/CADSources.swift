import CryptoKit
import Foundation

/// The STEP files that `import` steps read, by the hash of their bytes, shared by every window like `MeshStore`. A project
/// saves the bytes beside its meshes and puts them back when it opens, so a part can be built again without the file the
/// user imported it from.
public final class CADSources: @unchecked Sendable {
    public static let shared = CADSources()

    private let lock = NSLock()
    private var files: [String: Data] = [:]

    /// Keeps the bytes and returns their hash; the same bytes give the same hash.
    @discardableResult
    public func add(_ data: Data) -> String {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        lock.withLock { files[hash] = data }
        return hash
    }

    public func data(_ hash: String) -> Data? { lock.withLock { files[hash] } }
}

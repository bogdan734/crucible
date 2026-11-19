import Foundation

/// An OpenFOAM case as the files it is made of, each a dictionary in OpenFOAM's own text under one directory.
public struct FoamCase: Sendable {
    /// Each file by its path in the case, as `system/controlDict`.
    public private(set) var files: [String: String] = [:]

    public init() {}

    /// Adds the dictionary at `path`, OpenFOAM's header before `body`; `kind` is the header's class, as `volVectorField`.
    public mutating func add(_ path: String, kind: String = "dictionary", _ body: String) {
        let parts = path.split(separator: "/").map(String.init)
        files[path] = """
            FoamFile
            {
                version     2.0;
                format      ascii;
                class       \(kind);
                location    "\(parts.dropLast().joined(separator: "/"))";
                object      \(parts.last ?? path);
            }

            \(body)

            """
    }

    /// Adds a file that is no dictionary, as a surface's STL, as it is.
    public mutating func addFile(_ path: String, _ text: String) { files[path] = text }

    /// Writes every file under `directory`, making the folders it needs.
    public func write(to directory: URL) throws {
        for (path, text) in files {
            let file = directory.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    /// The folder of the last time a solver wrote in the case at `directory`, past the start.
    static func latestTime(in directory: URL) throws -> URL {
        let times = try FileManager.default.contentsOfDirectory(atPath: directory.path).compactMap { name in Double(name).map { (name: name, time: $0) } }
        guard let last = times.max(by: { $0.time < $1.time }), last.time > 0 else { throw FoamEngine.Failure("the solver wrote no time in \(directory.path)") }
        return directory.appendingPathComponent(last.name)
    }
}

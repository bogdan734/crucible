import Foundation

/// The files a call names, where a tool reads one or writes one.
extension ToolBox {
    /// The file `path` names: absolute, ending in one of `kinds` (two or more, without the dot). `example` is a name of the
    /// first kind, for the message.
    func filePath(_ arguments: JSONValue, kinds: [String], example: String) throws -> URL {
        let path = try string(arguments, "path")
        guard path.hasPrefix("/") else { throw Failure("path must be absolute, like /Users/you/Desktop/\(example)") }
        let file = URL(fileURLWithPath: path)
        guard kinds.contains(file.pathExtension.lowercased()) else {
            let named = kinds.map { ".\($0)" }
            throw Failure("path must end in \(named.dropLast().joined(separator: ", ")) or \(named[named.count - 1])")
        }
        return file
    }

    /// The file a tool writes: `filePath`, in a folder that exists. A file that is there is kept unless the call says to
    /// replace it.
    func newFile(_ arguments: JSONValue, kinds: [String], example: String) throws -> URL {
        let file = try filePath(arguments, kinds: kinds, example: example)
        let folder = file.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw Failure("the folder \(folder.path) does not exist")
        }
        if FileManager.default.fileExists(atPath: file.path), arguments["overwrite"] != true {
            throw Failure("\(file.path) exists; give overwrite: true to replace it")
        }
        return file
    }
}

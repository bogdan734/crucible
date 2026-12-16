import Foundation

/// The settings of one user, kept in a `.env` file of `KEY=value` lines so that keys and choices live in the user's own file and not
/// in the repository. A key in the process's environment wins over every file, and a file earlier in `locations` over a later one.
public struct DotEnv: Equatable, Sendable {
    private let values: [String: String]

    /// The settings `text` holds: `KEY=value`, `export KEY=value`, `#` comments, values in single or double quotes (a double-quoted
    /// value reads `\n` and `\"`), a comment after an unquoted value. A key with no value is not set.
    public init(parsing text: String) {
        var found: [String: String] = [:]
        for raw in text.replacingOccurrences(of: "\u{FEFF}", with: "").split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            guard Self.isKey(key) else { continue }
            let value = Self.value(String(line[line.index(after: equals)...]))
            if !value.isEmpty { found[key] = value }
        }
        values = found
    }

    /// The files read in order, the first file's settings winning; a file that cannot be read adds nothing.
    public init(files: [URL]) {
        var found: [String: String] = [:]
        for file in files.reversed() {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            found.merge(DotEnv(parsing: text).values) { _, new in new }
        }
        values = found
    }

    public subscript(key: String) -> String? { values[key] }

    /// The names of the settings that are set, sorted.
    public var keys: [String] { values.keys.sorted() }

    /// Where a user's file may be: the path in `CRUCIBLE_ENV`, then `.env` in the working directory (a checkout of the repository), then
    /// `~/Library/Application Support/Crucible/.env`, which the app finds wherever it is started from.
    public static func locations(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        directory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath),
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        var files: [URL] = []
        if let path = environment["CRUCIBLE_ENV"], !path.isEmpty { files.append(URL(fileURLWithPath: (path as NSString).expandingTildeInPath)) }
        files.append(directory.appending(path: ".env"))
        files.append(userFile(home: home))
        return files
    }

    /// Makes the user's file from the template (`.env.example` of the repository) when there is none, and gives its address. The folder
    /// is made too. A file that exists is never touched: it holds the person's keys.
    @discardableResult
    public static func createUserFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let file = userFile(home: home)
        guard !FileManager.default.fileExists(atPath: file.path) else { return file }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try template.write(to: file, atomically: true, encoding: .utf8)
        // Keys live in it: for its owner alone.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file
    }

    /// The file that belongs to the person using this Mac.
    public static func userFile(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: "Library/Application Support/Crucible/.env")
    }

    /// The value of `key` as the process sees it now: its environment first, then the files, read afresh so that an edit of the file
    /// counts at once. Nil when it is set nowhere or set to nothing.
    public static func value(
        _ key: String, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = locations()
    ) -> String? {
        if let set = environment[key], !set.isEmpty { return set }
        return DotEnv(files: files)[key]
    }

    private static func isKey(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, first == "_" || (first.isASCII && first.properties.isAlphabetic) else { return false }
        return text.unicodeScalars.allSatisfy { $0 == "_" || ($0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0))) }
    }

    private static func value(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { return "" }
        if text.hasPrefix("\""), let close = text.dropFirst().lastIndex(of: "\"") {
            return String(text[text.index(after: text.startIndex)..<close]).replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\\"", with: "\"")
        }
        if text.hasPrefix("'"), let close = text.dropFirst().lastIndex(of: "'") { return String(text[text.index(after: text.startIndex)..<close]) }
        if let comment = text.range(of: " #") { return text[..<comment.lowerBound].trimmingCharacters(in: .whitespaces) }
        return text
    }
}

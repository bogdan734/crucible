import Foundation
import Testing

@testable import CrucibleAssistant

/// The per-user `.env` file: how its lines are read, which file wins, and that the process's environment wins over all of them.
@Suite struct DotEnvTests {
    @Test func linesAreReadWithQuotesCommentsAndExport() {
        let env = DotEnv(parsing: """
            # a comment
            ANTHROPIC_API_KEY=sk-test-1
            export GROQ_API_KEY = "gsk test"
            MISTRAL_API_KEY='m-key'
            CRUCIBLE_MODEL=gpt-oss-20b # the small one
            QUOTED="line one\\nline \\"two\\""
            EMPTY=
            ONLY_A_COMMENT=   # https://example.test/keys
            not a setting
            1BAD=x
            HASH_IN_VALUE=abc#def
            """)
        #expect(env["ANTHROPIC_API_KEY"] == "sk-test-1")
        #expect(env["GROQ_API_KEY"] == "gsk test" && env["MISTRAL_API_KEY"] == "m-key")
        #expect(env["CRUCIBLE_MODEL"] == "gpt-oss-20b", "a comment after a value is not part of it")
        #expect(env["QUOTED"] == "line one\nline \"two\"")
        #expect(env["EMPTY"] == nil && env["1BAD"] == nil && env["HASH_IN_VALUE"] == "abc#def")
        #expect(env["ONLY_A_COMMENT"] == nil, "a key left empty with a comment after it is empty, not the comment")
        #expect(env.keys == ["ANTHROPIC_API_KEY", "CRUCIBLE_MODEL", "GROQ_API_KEY", "HASH_IN_VALUE", "MISTRAL_API_KEY", "QUOTED"])
    }

    @Test func aByteOrderMarkAndWindowsLineEndsDoNotSpoilTheFirstKey() {
        let env = DotEnv(parsing: "\u{FEFF}FIRST=1\r\nSECOND=2\r\n")
        #expect(env["FIRST"] == "1" && env["SECOND"] == "2")
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dotenv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func anEarlierFileWinsAndAMissingFileAddsNothing() throws {
        let folder = try folder()
        let (first, second, missing) = (folder.appending(path: "first.env"), folder.appending(path: "second.env"), folder.appending(path: "gone.env"))
        try "A=from-first\nB=only-first\n".write(to: first, atomically: true, encoding: .utf8)
        try "A=from-second\nC=only-second\n".write(to: second, atomically: true, encoding: .utf8)
        let env = DotEnv(files: [missing, first, second])
        #expect(env["A"] == "from-first" && env["B"] == "only-first" && env["C"] == "only-second")
    }

    @Test func theProcessEnvironmentWinsOverTheFilesAndAnEmptyOneDoesNot() throws {
        let folder = try folder()
        let file = folder.appending(path: ".env")
        try "OPENROUTER_API_KEY=from-file\nGEMINI_API_KEY=from-file\n".write(to: file, atomically: true, encoding: .utf8)
        let environment = ["OPENROUTER_API_KEY": "from-process", "GEMINI_API_KEY": ""]
        #expect(DotEnv.value("OPENROUTER_API_KEY", environment: environment, files: [file]) == "from-process")
        #expect(DotEnv.value("GEMINI_API_KEY", environment: environment, files: [file]) == "from-file")
        #expect(DotEnv.value("GROQ_API_KEY", environment: environment, files: [file]) == nil)
    }

    @Test func aFileIsReadAfreshSoAnEditCountsAtOnce() throws {
        let file = try folder().appending(path: ".env")
        try "K=one\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(DotEnv.value("K", environment: [:], files: [file]) == "one")
        try "K=two\n".write(to: file, atomically: true, encoding: .utf8)
        #expect(DotEnv.value("K", environment: [:], files: [file]) == "two")
    }

    @Test func theLocationsAreTheNamedFileThenTheWorkingFolderThenTheUsersOwn() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let directory = URL(fileURLWithPath: "/work/crucible")
        #expect(DotEnv.locations(environment: [:], directory: directory, home: home).map(\.path) == [
            "/work/crucible/.env", "/Users/someone/Library/Application Support/Crucible/.env",
        ])
        #expect(DotEnv.locations(environment: ["CRUCIBLE_ENV": "/etc/crucible.env"], directory: directory, home: home).map(\.path).first == "/etc/crucible.env")
        #expect(DotEnv.userFile(home: home).path == "/Users/someone/Library/Application Support/Crucible/.env")
    }
}

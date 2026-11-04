import CrucibleCore
import CrucibleFlow
import Foundation

let usage = "usage: crucible version | crucible new <path.crucible>\n"
let arguments = Array(CommandLine.arguments.dropFirst())

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

switch arguments.first {
case "version" where arguments.count == 1:
    print("crucible \(CrucibleVersion.string), project format \(ProjectPackage.formatVersion)")
case "new" where arguments.count == 2:
    let url = URL(fileURLWithPath: arguments[1])
    if FileManager.default.fileExists(atPath: url.path) { fail("\(url.path) already exists", code: 1) }
    do {
        try ProjectPackage.write(FlowKinds.starterGraph(), []).write(to: url, options: [], originalContentsURL: nil)
    } catch {
        fail("cannot write \(url.path): \(error)", code: 1)
    }
    print(url.path)
default:
    fail(usage, code: 2)
}

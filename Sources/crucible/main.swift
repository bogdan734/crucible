import CrucibleCore
import Foundation

let usage = "usage: crucible version\n"

switch CommandLine.arguments.dropFirst().first {
case "version":
    print("crucible \(CrucibleVersion.string), project format \(ProjectPackage.formatVersion)")
default:
    FileHandle.standardError.write(Data(usage.utf8))
    exit(2)
}

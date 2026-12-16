import Foundation
import Testing

@testable import CrucibleCore

/// Where the programs outside git are looked for, so that a copy of the project anywhere on a Mac finds them.
@Suite struct VendorTests {
    @Test func theFolderIsTheSourceTreesUnlessTheEnvironmentNamesOne() {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        #expect(Vendor.folder(environment: [:]).path == root.appending(path: "vendor").path)
        #expect(Vendor.folder(environment: ["CRUCIBLE_VENDOR": ""]).path == root.appending(path: "vendor").path)
        #expect(Vendor.folder(environment: ["CRUCIBLE_VENDOR": "~/elsewhere"]).path == NSHomeDirectory() + "/elsewhere")
    }

    @Test func anApplicationInTheFolderWinsThenTheInstalledOneElseTheFolderIsWhereItIsMissedFrom() throws {
        let files = FileManager.default
        let base = files.temporaryDirectory.appending(path: "vendor-test-\(UUID().uuidString)")
        defer { try? files.removeItem(at: base) }
        let (vendor, installed) = (base.appending(path: "vendor"), base.appending(path: "Applications"))
        for folder in [vendor.appending(path: "FreeCAD.app"), installed.appending(path: "FreeCAD.app"), installed.appending(path: "OpenFOAM-v2606.app")] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        func found(_ path: String) -> String {
            Vendor.application(path, environment: ["CRUCIBLE_VENDOR": vendor.path], installed: installed).path
        }
        #expect(found("FreeCAD.app") == vendor.appending(path: "FreeCAD.app").path)
        #expect(found("openfoam/OpenFOAM-v2606.app") == installed.appending(path: "OpenFOAM-v2606.app").path)
        #expect(found("Nothing.app") == vendor.appending(path: "Nothing.app").path)
    }
}

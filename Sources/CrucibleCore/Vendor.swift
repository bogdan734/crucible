import Foundation

/// The programs Crucible runs that git does not keep: FreeCAD, OpenFOAM, Chrono's bridge. They stand in `vendor` of the source tree
/// the program was built from, or in the folder `CRUCIBLE_VENDOR` names; an application may also be installed in /Applications.
public enum Vendor {
    public static func folder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let named = environment["CRUCIBLE_VENDOR"], !named.isEmpty { return URL(fileURLWithPath: (named as NSString).expandingTildeInPath) }
        // This file is Sources/CrucibleCore/Vendor.swift, two folders below the tree's root.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return root.appending(path: "vendor")
    }

    /// The application at `path` in the vendor folder; when it is not there, the one of the same name in `installed`; when it is in
    /// neither, the vendor path, which the message that it is missing names.
    public static func application(
        _ path: String, environment: [String: String] = ProcessInfo.processInfo.environment,
        installed: URL = URL(fileURLWithPath: "/Applications")
    ) -> URL {
        let vendored = folder(environment: environment).appending(path: path)
        let elsewhere = installed.appending(path: vendored.lastPathComponent)
        let files = FileManager.default
        return !files.fileExists(atPath: vendored.path) && files.fileExists(atPath: elsewhere.path) ? elsewhere : vendored
    }
}

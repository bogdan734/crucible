import Foundation

/// Runs OpenFOAM's applications as processes of the native macOS build in `vendor/openfoam` (github.com/gerlero/openfoam-app,
/// GPL-3), each in a case directory, as FreeCAD runs CalculiX for the strength studies: the case is written here, solved there, read
/// back here.
public struct FoamEngine: Sendable {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// Where the plan puts the app.
    public static let defaultApp = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop/crucible/vendor/openfoam/OpenFOAM-v2606.app")

    /// The app's launcher: it mounts the app's disk image and runs a command in OpenFOAM's environment.
    let launcher: URL

    public init(app: URL = FoamEngine.defaultApp) {
        launcher = app.appendingPathComponent("Contents/Resources/etc/openfoam")
    }

    public static func isAvailable(at app: URL = FoamEngine.defaultApp) -> Bool {
        FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/Resources/etc/openfoam").path)
    }

    /// Runs `application` with `arguments` on the case in `directory` and gives its log; a run that fails, or is still going after
    /// `timeout` s and is stopped, says so with the log's last lines.
    public func run(_ application: String, _ arguments: [String] = [], in directory: URL, timeout: TimeInterval) async throws(Failure) -> String {
        let process = Process()
        process.executableURL = launcher
        process.arguments = [application] + arguments + ["-case", directory.path]
        let log = directory.appendingPathComponent("log.\(application)")
        guard FileManager.default.createFile(atPath: log.path, contents: nil), let handle = try? FileHandle(forWritingTo: log) else {
            throw Failure("cannot write \(log.path)")
        }
        process.standardOutput = handle
        process.standardError = handle
        let status: Int32, started = Date()
        do {
            // A cancelled task stops the application with it.
            status = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int32, Error>) in
                    process.terminationHandler = { finished in done.resume(returning: finished.terminationStatus) }
                    do { try process.run() } catch {
                        process.terminationHandler = nil
                        done.resume(throwing: error)
                        return
                    }
                    let watched = process
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if watched.isRunning { watched.terminate() } }
                }
            } onCancel: {
                if process.isRunning { process.terminate() }
            }
        } catch {
            try? handle.close()
            throw Failure("\(application) did not start: \(error)")
        }
        try? handle.close()
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        guard status == 0, process.terminationReason == .exit else {
            let tail = text.split(separator: "\n").suffix(12).joined(separator: "\n")
            // Past its time the run was stopped, whatever it then said: MPI leaves with a status of its own.
            let reason = Date().timeIntervalSince(started) >= timeout ? "was stopped after \(Int(timeout)) s"
                : process.terminationReason == .uncaughtSignal ? "crashed (signal \(status))" : "failed (status \(status))"
            throw Failure("\(application) \(reason):\n\(tail)")
        }
        return text
    }

    /// Runs `solver` on the case with `processes` processes, when more than one split by decomposePar and run by MPI, and gives
    /// its log.
    @discardableResult
    public func run(solver: String, processes: Int, in directory: URL, timeout: TimeInterval) async throws(Failure) -> String {
        guard processes > 1 else { return try await run(solver, in: directory, timeout: timeout) }
        _ = try await run("decomposePar", ["-force"], in: directory, timeout: 600)
        return try await run("mpirun", ["-np", "\(processes)", solver, "-parallel"], in: directory, timeout: timeout)
    }
}

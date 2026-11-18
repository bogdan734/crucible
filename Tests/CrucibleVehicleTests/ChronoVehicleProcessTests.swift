import Foundation
import Testing

@testable import CrucibleVehicle

/// How a run deals with its bridge, tried on stand-ins that need no Chrono: how it waits for the bridge's end, a run past its time,
/// a crash.
@Suite(.serialized) struct ChronoVehicleProcessTests {
    @Test(.timeLimit(.minutes(1))) func eightLanesOfRunsAllComeBack() async throws {
        // A bridge that reads its request, refuses, closes its output and takes 50 ms more to leave. Waiting for its end with
        // `Process.waitUntilExit` in an async function left a run hanging for good, the process long gone.
        let script = try bridge("cat > /dev/null\necho '{\"ok\": false, \"error\": \"not today\"}'\nexec >&- 2>&-\nsleep 0.05")
        defer { try? FileManager.default.removeItem(at: script) }
        let vehicle = ChronoVehicle(bridge: script)
        let refused = await withTaskGroup(of: Int.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    var refused = 0
                    for _ in 0..<25 {
                        do { _ = try await vehicle.run(.init(model: "sedan", test: .acceleration), timeout: 30) } catch {
                            if (error as? ChronoVehicle.Failure) == ChronoVehicle.Failure("not today") { refused += 1 }
                        }
                    }
                    return refused
                }
            }
            return await group.reduce(0, +)
        }
        #expect(refused == 200)
    }

    @Test(.timeLimit(.minutes(1))) func aRunPastItsTimeIsStoppedAndSaid() async throws {
        let script = try bridge("cat > /dev/null\nexec sleep 30")
        defer { try? FileManager.default.removeItem(at: script) }
        await #expect(throws: ChronoVehicle.Failure("the test was stopped after 1 s")) {
            _ = try await ChronoVehicle(bridge: script).run(.init(model: "sedan", test: .acceleration), timeout: 1)
        }
    }

    @Test(.timeLimit(.minutes(1))) func aBridgeThatCrashesIsSaid() async throws {
        let script = try bridge("cat > /dev/null\nkill -9 $$")
        defer { try? FileManager.default.removeItem(at: script) }
        await #expect(throws: ChronoVehicle.Failure("the bridge crashed")) {
            _ = try await ChronoVehicle(bridge: script).run(.init(model: "sedan", test: .acceleration), timeout: 30)
        }
    }

    /// A stand-in bridge: a shell script of `body`, in the temporary directory.
    private func bridge(_ body: String) throws -> URL {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-bridge-\(UUID().uuidString).sh")
        try "#!/bin/sh\n\(body)\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}

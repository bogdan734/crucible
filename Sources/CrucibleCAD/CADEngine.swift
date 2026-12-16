import CrucibleGeometry
import Foundation
import simd

public struct CADResult: Equatable, Sendable {
    public var step: URL
    public var stl: URL
    /// Cubic metres.
    public var volume: Double
    /// Metres.
    public var bounds: AABB
    public var valid: Bool
    public var faces: Int
    public var edges: Int
    public var triangles: Int
    /// One entry per sketch that still has freedom (a dimension or constraint is missing).
    public var looseSketches: [LooseSketch]
    /// What each feature made, in order, read back from its solid after the step.
    public var steps: [Step] = []
    /// How many separate solids the result is; more than one means pieces that do not touch.
    public var solids = 1
    /// Where the mass is and how it resists turning, for a density of 1; see `CADMassProperties`.
    public var massProperties = CADMassProperties.none

    public struct LooseSketch: Equatable, Sendable {
        public var feature: String
        public var freedom: Int
    }

    public struct Step: Equatable, Sendable {
        public var id: String
        public var kind: String
        /// Cubic metres.
        public var volume: Double
        /// The box round the solid, metres.
        public var size: SIMD3<Double>
        /// The solid the step worked on, with its volume then: a cut, a pocket, a round, a union, a pad joined to something, or
        /// the source of an array.
        public var base: String?
        public var baseVolume: Double?
    }
}

public enum CADError: Error, Equatable, CustomStringConvertible {
    case engineMissing(String)
    case engineDied
    /// A request that FreeCAD had not answered after `seconds`: it was stopped.
    case timedOut(seconds: Int)
    case feature(index: Int, name: String, message: String)
    case failed(String)
    /// A study that lets the material flow found no balance past this share of its loads: the part gives way there.
    case collapsed(carried: Double)

    public var description: String {
        switch self {
        case .engineMissing(let path): "FreeCAD is not at \(path)"
        case .engineDied: "the CAD engine stopped answering"
        case .timedOut(let seconds):
            "the CAD engine did not answer in \(seconds) s and was stopped: the part is too heavy, or a step has got stuck; make it simpler"
        case .feature(let index, let name, let message): "feature \(index) (\(name)): \(message)"
        case .failed(let message): message
        case .collapsed(let carried): String(format: "the part gives way at about %.0f %% of the loads", carried * 100)
        }
    }
}

/// Builds solids with FreeCAD running without a window. The project keeps the recipe; this actor
/// turns a recipe into a STEP file, a mesh and numbers, and remembers the answer by hash.
public actor CADEngine {
    /// Where `scripts/fetch-freecad` and the plan put FreeCAD.
    public static let defaultApp = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Desktop/crucible/vendor/FreeCAD.app")

    /// The script FreeCAD runs: a resource of this module. An app carries it in its own Resources, where `scripts/bundle` puts
    /// the module's resource bundle; SwiftPM's lookup finds a bundle only beside the executable or at the path of the build,
    /// which an installed app cannot count on.
    static let bridge = packagedBridge(in: Bundle.main.resourceURL) ?? Bundle.module.url(forResource: "cad_bridge", withExtension: "py")

    static func packagedBridge(in resources: URL?) -> URL? {
        guard let script = resources?.appendingPathComponent("Crucible_CrucibleCAD.bundle/cad_bridge.py"),
            FileManager.default.fileExists(atPath: script.path)
        else { return nil }
        return script
    }

    private let app: URL
    private let work: URL
    private var process: Process?
    private var input: FileHandle?
    private var nextID = 0
    private var waiting: [Int: CheckedContinuation<Data, Error>] = [:]
    private var watchdogs: [Int: Task<Void, Never>] = [:]
    private let timeout: TimeInterval
    private var ready: CheckedContinuation<Void, Error>?
    private var cache: [String: CADResult] = [:]
    private var buffer = Data()

    /// `timeout` is how long a request may wait for its answer, seconds: a build runs in seconds and a stress study in a minute or two,
    /// so a request that is past minutes is stuck.
    public init(app: URL = CADEngine.defaultApp, work: URL? = nil, timeout: TimeInterval = 300) {
        self.app = app
        self.timeout = timeout
        self.work = work ?? FileManager.default.temporaryDirectory.appendingPathComponent("crucible-cad")
    }

    public static func isAvailable(at app: URL = CADEngine.defaultApp) -> Bool {
        FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/Resources/bin/freecadcmd").path)
    }

    /// A new file in the engine's work folder, for a result too big to send back in a reply.
    func newFile(extension name: String) -> URL { work.appendingPathComponent("\(UUID().uuidString).\(name)") }

    /// The answer this engine already has for `key`, when its files are still there.
    private func answered(_ key: String) -> CADResult? {
        guard let hit = cache[key], FileManager.default.fileExists(atPath: hit.step.path) else { return nil }
        return hit
    }

    /// True when this engine has built `recipe` before, so that `run` answers at once.
    public func hasBuilt(_ recipe: CADRecipe) -> Bool { answered(recipe.hash) != nil }

    public func run(_ recipe: CADRecipe) async throws -> CADResult {
        let key = recipe.hash
        if let hit = answered(key) { return hit }
        let stem = work.appendingPathComponent(key)
        let reply = try await request(["out": stem.path, "imports": try stageImports(of: recipe).path, "recipe": try recipe.resolvedJSON()])
        let result = try Self.result(from: reply, stem: stem)
        cache[key] = result
        return result
    }

    /// Puts the STEP files the recipe's `import` steps read where the bridge looks for them, one file for each hash.
    func stageImports(of recipe: CADRecipe) throws -> URL {
        let folder = work.appendingPathComponent("imports")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, feature) in recipe.features.enumerated() where feature.kind == .import {
            guard let hash = feature.file, let bytes = CADSources.shared.data(hash) else {
                throw CADError.feature(index: index, name: feature.id, message: "its STEP file is not in the project")
            }
            let file = folder.appendingPathComponent("\(hash).step")
            if !FileManager.default.fileExists(atPath: file.path) { try bytes.write(to: file, options: .atomic) }
        }
        return folder
    }

    /// One request to the bridge and its answer. A reply that says it failed becomes an error; an engine that died
    /// is started again once.
    func request(_ body: [String: Any]) async throws -> [String: Any] {
        let raw: Data
        do {
            raw = try await send(body)
        } catch CADError.engineDied {
            raw = try await send(body)
        }
        guard let reply = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            throw CADError.failed("the engine's reply is not an object")
        }
        if reply["ok"] as? Bool != true {
            let message = reply["error"] as? String ?? "unknown error"
            if let index = reply["feature"] as? Int {
                throw CADError.feature(index: index, name: reply["name"] as? String ?? "", message: message)
            }
            throw CADError.failed(message)
        }
        return reply
    }

    private static func result(from reply: [String: Any], stem: URL) throws -> CADResult {
        func triple(_ name: String) throws -> SIMD3<Double> {
            guard let values = reply[name] as? [Double], values.count == 3 else { throw CADError.failed("reply lacks \(name)") }
            return SIMD3(values[0], values[1], values[2]) / 1000
        }
        guard let volume = reply["volume"] as? Double else { throw CADError.failed("reply lacks volume") }
        return CADResult(
            step: stem.appendingPathExtension("step"), stl: stem.appendingPathExtension("stl"),
            volume: volume / 1e9, bounds: AABB(min: try triple("min"), max: try triple("max")),
            valid: reply["valid"] as? Bool ?? false, faces: reply["faces"] as? Int ?? 0,
            edges: reply["edges"] as? Int ?? 0, triangles: reply["triangles"] as? Int ?? 0,
            looseSketches: (reply["loose_sketches"] as? [[String: Any]] ?? []).compactMap {
                guard let feature = $0["feature"] as? String, let freedom = $0["freedom"] as? Int else { return nil }
                return CADResult.LooseSketch(feature: feature, freedom: freedom)
            },
            steps: (reply["steps"] as? [[String: Any]] ?? []).compactMap(step(from:)), solids: reply["solids"] as? Int ?? 1,
            massProperties: try massProperties(from: reply))
    }

    /// The centre of mass and the inertia tensor the bridge measured, in millimetres and mm⁵.
    private static func massProperties(from reply: [String: Any]) throws -> CADMassProperties {
        guard let centre = reply["center_of_mass"] as? [Double], centre.count == 3, let inertia = reply["inertia"] as? [Double],
            inertia.count == 6
        else { throw CADError.failed("reply lacks the mass properties") }
        return CADMassProperties(
            centerOfMass: SIMD3(centre[0], centre[1], centre[2]) / 1000,
            diagonal: SIMD3(inertia[0], inertia[1], inertia[2]) / 1e15, products: SIMD3(inertia[3], inertia[4], inertia[5]) / 1e15)
    }

    /// One entry of the bridge's trace; the bridge speaks millimetres.
    private static func step(from entry: [String: Any]) -> CADResult.Step? {
        guard let id = entry["id"] as? String, let kind = entry["kind"] as? String, let volume = entry["volume"] as? Double,
            let low = entry["min"] as? [Double], let high = entry["max"] as? [Double], low.count == 3, high.count == 3
        else { return nil }
        return CADResult.Step(
            id: id, kind: kind, volume: volume / 1e9, size: (SIMD3(high[0], high[1], high[2]) - SIMD3(low[0], low[1], low[2])) / 1000,
            base: entry["base"] as? String, baseVolume: (entry["base_volume"] as? Double).map { $0 / 1e9 })
    }

    private func send(_ body: [String: Any]) async throws -> Data {
        try await start()
        nextID += 1
        let id = nextID
        var line = try JSONSerialization.data(withJSONObject: body.merging(["id": id]) { $1 })
        line.append(0x0A)
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            watchdogs[id] = Task { [self] in
                try? await Task.sleep(for: .seconds(timeout))
                if !Task.isCancelled { expire(id) }
            }
            do { try input?.write(contentsOf: line) } catch {
                waiting[id] = nil
                watchdogs.removeValue(forKey: id)?.cancel()
                continuation.resume(throwing: CADError.engineDied)
            }
        }
    }

    /// The request `id` has waited as long as it may: it gets the error, and FreeCAD is killed, since a boolean that does not end
    /// does not end for being asked again. The requests that were waiting behind it are told the engine died, and are sent again
    /// to a new one.
    private func expire(_ id: Int) {
        watchdogs[id] = nil
        guard let continuation = waiting.removeValue(forKey: id) else { return }
        continuation.resume(throwing: CADError.timedOut(seconds: Int(timeout.rounded())))
        if let child = process, child.isRunning { kill(child.processIdentifier, SIGKILL) }
    }

    private func start() async throws {
        if let process {
            if process.isRunning { return }
            // Gone, though Foundation has not said so yet.
            died(process.processIdentifier)
        }
        let bin = app.appendingPathComponent("Contents/Resources/bin/freecadcmd")
        guard FileManager.default.isExecutableFile(atPath: bin.path) else { throw CADError.engineMissing(app.path) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        guard let bridge = Self.bridge else { throw CADError.failed("cad_bridge.py is not in the bundle") }
        // FreeCAD imports the script, and its Python (which ignores the environment) writes bytecode next to what it imports.
        // The app bundle is signed and must not grow files, so the copy in the work folder is what runs; engines that start
        // together write the same bytes, and the write is atomic.
        let script = work.appendingPathComponent("cad_bridge.py")
        try Data(contentsOf: bridge).write(to: script, options: .atomic)
        let child = Process()
        child.executableURL = bin
        child.arguments = [script.path]
        let stdin = try Self.inputPipe(), stdout = Pipe()
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        buffer = Data()
        // The pipe gives a long reply in pieces. They go on in the order they were read, through one stream: a task for each piece
        // may start in the other order, and a reply put together wrongly is lost, with its request waiting for ever.
        let (pieces, feed) = AsyncStream.makeStream(of: Data.self)
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let piece = handle.availableData
            if piece.isEmpty {
                handle.readabilityHandler = nil
                feed.finish()
            } else {
                feed.yield(piece)
            }
        }
        Task { [weak self] in
            for await piece in pieces { await self?.received(piece) }
        }
        child.terminationHandler = { [weak self] child in
            let pid = child.processIdentifier
            Task { await self?.died(pid) }
        }
        try child.run()
        process = child
        input = stdin.fileHandleForWriting
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            ready = continuation
        }
    }

    private func received(_ chunk: Data) {
        buffer.append(chunk)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<end]
            buffer = buffer[buffer.index(after: end)...]
            guard let text = String(data: line, encoding: .utf8), text.hasPrefix("@@CAD ") else { continue }
            let payload = Data(text.dropFirst(6).utf8)
            guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { continue }
            if object["ready"] != nil {
                ready?.resume()
                ready = nil
            } else if let id = object["id"] as? Int {
                watchdogs.removeValue(forKey: id)?.cancel()
                waiting.removeValue(forKey: id)?.resume(returning: payload)
            }
        }
    }

    /// The pipe requests go to FreeCAD through. Once FreeCAD is gone a write to it fails with an error, which the caller handles;
    /// left as it is, the system sends SIGPIPE instead, and that ends the whole process, app or tests.
    static func inputPipe() throws -> Pipe {
        let pipe = Pipe()
        guard fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw CADError.failed("the pipe to FreeCAD cannot be kept from signalling (errno \(errno))")
        }
        return pipe
    }

    /// The FreeCAD now running, if one is.
    var processIdentifier: Int32? { process?.processIdentifier }

    /// The engine `pid` is gone: whatever waits on it hears so. A late word of an engine that was already replaced changes nothing.
    func died(_ pid: Int32) {
        guard process?.processIdentifier == pid else { return }
        process = nil
        input = nil
        ready?.resume(throwing: CADError.engineDied)
        ready = nil
        for continuation in waiting.values { continuation.resume(throwing: CADError.engineDied) }
        waiting = [:]
        for watchdog in watchdogs.values { watchdog.cancel() }
        watchdogs = [:]
    }

    /// Stops the engine; the next `run` starts a new one.
    public func stop() { process?.terminate() }
}

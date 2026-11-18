import CrucibleWorld
import Foundation

/// Drives Project Chrono's vehicles (BSD-3) through the bridge `scripts/build-vehicle` builds in `vendor/chrono/bridge`: a test asked
/// in JSON on the bridge's input, its measurements read from its output (`Tools/vehicle/crucible_vehicle.cpp`).
public struct ChronoVehicle: Sendable {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public enum Test: String, Codable, Sendable {
        /// Full throttle from rest along a straight road.
        case acceleration
        /// Full throttle to `from`, then the brake held down to a stop, an antilock system easing a wheel's brake as it locks.
        case braking
        /// Round a circle of `radius` (300 ft when nil), the speed rising slowly until the car runs wide of it.
        case skidpad
    }

    public struct Request: Codable, Sendable {
        /// The body's drag: its coefficient and frontal area, m².
        public struct Aero: Codable, Sendable {
            public var cd: Double
            public var area: Double
        }

        /// One of Chrono's models, `bmw_e90` or `sedan`, or the folder of a vehicle's JSON files (`ChronoVehicleFiles`).
        public var model: String?
        public var definition: String?
        public var aero: Aero?
        public var test: Test
        /// m/s: the speeds an acceleration times.
        public var speeds: [Double]
        /// m/s: the speed braking starts from.
        public var from: Double?
        /// Whether braking has the antilock system; without it a locked wheel slides.
        public var antilock: Bool
        /// The road's heights along it, [m along, m up] from its start: nil for a level road.
        public var profile: [[Double]]?
        /// m: the skidpad's circle.
        public var radius: Double?
        /// The ground's coefficient of friction.
        public var friction: Double
        /// s: the integration step and the longest the test may run, 150 on the skidpad and 40 otherwise when not given.
        public var step: Double
        public var duration: Double

        public init(
            model: String, test: Test, speeds: [Double] = [], from: Double? = nil, antilock: Bool = true, profile: [[Double]]? = nil,
            radius: Double? = nil, friction: Double = 0.9, step: Double = 1e-3, duration: Double? = nil
        ) {
            (self.model, self.test, self.speeds, self.from, self.antilock, self.profile, self.radius) = (model, test, speeds, from, antilock, profile, radius)
            (self.friction, self.step, self.duration) = (friction, step, duration ?? (test == .skidpad ? 150 : 40))
        }

        public init(
            definition: URL, aero: Aero, test: Test, speeds: [Double] = [], from: Double? = nil, antilock: Bool = true, profile: [[Double]]? = nil,
            radius: Double? = nil, friction: Double = 0.9, step: Double = 1e-3, duration: Double? = nil
        ) {
            (self.definition, self.aero, self.test, self.speeds, self.from, self.antilock) = (definition.path, aero, test, speeds, from, antilock)
            (self.profile, self.radius, self.friction, self.step, self.duration) = (profile, radius, friction, step, duration ?? (test == .skidpad ? 150 : 40))
        }
    }

    /// What a test measured: when each speed was reached and how far the car had gone, the stop (time and distance from the brake
    /// going on), the top speed, and samples every 0.05 s of time, speed, distance and gear.
    public struct Answer: Decodable, Sendable, Equatable {
        public struct Reached: Decodable, Sendable, Equatable {
            public var speed: Double
            public var time: Double
            public var distance: Double
        }

        public struct Stop: Decodable, Sendable, Equatable {
            public var time: Double
            public var distance: Double
        }

        /// The fastest the car still held within half a metre of the circle: its speed and v²/R there, m/s².
        public struct Skidpad: Decodable, Sendable, Equatable {
            public var radius: Double
            public var speed: Double
            public var lateral: Double
        }

        public var model: String
        public var mass: Double
        public var top: Double
        public var reached: [Reached]
        public var stop: Stop?
        public var skidpad: Skidpad?
        public var samples: [[Double]]
    }

    private struct Reply: Decodable {
        var ok: Bool
        var error: String?
    }

    /// Where the plan builds the bridge.
    public static let defaultBridge = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop/crucible/vendor/chrono/bridge/crucible_vehicle")

    let bridge: URL

    public init(bridge: URL = ChronoVehicle.defaultBridge) { self.bridge = bridge }

    public static func isAvailable(at bridge: URL = ChronoVehicle.defaultBridge) -> Bool { FileManager.default.isExecutableFile(atPath: bridge.path) }

    /// Drives the car `spec` describes on `surface` along `profile` (a level road when nil), its files written into a fresh folder
    /// of the temporary directory, the body's drag from its Cd and frontal area. The tyre's grip and rolling resistance are the
    /// spec's on asphalt, on another surface scaled as the surfaces' table has it against asphalt.
    public func run(
        _ spec: VehicleSpec, _ test: Test, speeds: [Double] = [], from: Double? = nil, on surface: WorldSurface = .asphalt, profile: [[Double]]? = nil,
        antilock: Bool = true, radius: Double? = nil, timeout: TimeInterval
    ) async throws(Failure) -> Answer {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-vehicle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        do { try ChronoVehicleFiles(Self.rolling(spec, on: surface)).write(to: folder) } catch {
            throw Failure("the vehicle's files cannot be written: \(error)")
        }
        let aero = Request.Aero(cd: spec.dragCoefficient, area: spec.frontalArea)
        let request = Request(
            definition: folder, aero: aero, test: test, speeds: speeds, from: from, antilock: antilock, profile: profile, radius: radius,
            friction: Self.grip(spec, on: surface))
        return try await run(request, timeout: timeout)
    }

    /// The spec as it rolls on `surface`: its tyre's rolling resistance scaled as the surfaces' table has it against asphalt.
    static func rolling(_ spec: VehicleSpec, on surface: WorldSurface) -> VehicleSpec {
        var rolling = spec
        rolling.tire.rollingResistance *= surface.rollingResistance / WorldSurface.asphalt.rollingResistance
        return rolling
    }

    /// The ground's friction for the spec's tyre on `surface`: its grip on asphalt scaled as the surfaces' table has it.
    static func grip(_ spec: VehicleSpec, on surface: WorldSurface) -> Double {
        spec.tire.friction * surface.friction / WorldSurface.asphalt.friction
    }

    /// Runs `request`; a refusal says the bridge's reason, a run past `timeout` s is stopped and said.
    public func run(_ request: Request, timeout: TimeInterval) async throws(Failure) -> Answer {
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = bridge
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, errors)
        let (ended, end) = AsyncStream<Void>.makeStream()
        process.terminationHandler = { _ in end.finish() }
        let asked: Data
        do { asked = try JSONEncoder().encode(request) } catch { throw Failure("the request cannot be written: \(error)") }
        let started = Date()
        do { try process.run() } catch { throw Failure("the bridge did not start: \(error)") }
        // The answer is read while the bridge writes it: a full pipe would stop the bridge, and waiting for its end would wait forever.
        let (outputHandle, errorHandle) = (output.fileHandleForReading, errors.fileHandleForReading)
        let reading = Task.detached { outputHandle.readDataToEndOfFile() }
        let complaining = Task.detached { errorHandle.readDataToEndOfFile() }
        input.fileHandleForWriting.write(asked)
        try? input.fileHandleForWriting.close()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
        let data = await reading.value, complaints = await complaining.value
        // `Process.waitUntilExit` in an async function can wait for good for a bridge long gone. The end comes through the handler; a
        // detached wait is not cut short by a cancelled run, and the exit status is there only once the bridge has ended.
        await Task.detached { for await _ in ended {} }.value
        if process.terminationReason == .uncaughtSignal {
            throw Failure(Date().timeIntervalSince(started) >= timeout ? "the test was stopped after \(Int(timeout)) s" : "the bridge crashed")
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            let said = String(data: complaints, encoding: .utf8) ?? ""
            throw Failure("the bridge gave no answer: \(said.split(separator: "\n").suffix(5).joined(separator: "\n"))")
        }
        guard reply.ok else { throw Failure(reply.error ?? "the bridge refused without a reason") }
        do { return try JSONDecoder().decode(Answer.self, from: data) } catch { throw Failure("the bridge's answer cannot be read: \(error)") }
    }
}

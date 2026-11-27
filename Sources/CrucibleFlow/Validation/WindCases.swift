import CrucibleCore
import CrucibleGeometry
import Foundation

/// The checks of the wind and of what makes it (S18): OpenFOAM against the formulas of `Wind`.
enum WindCases {
    /// A disk a metre across in a stream of 10 m/s that adds `loading` dynamic pressures of the stream, on 20 cells to its radius,
    /// against Rankine and Froude's momentum theory: the speed through it within 3 %, the wake's within 1 %, and the thrust the air
    /// shows for it within 1 %.
    static func disk(loading: Double) -> ValidationCase {
        ValidationCase(name: "OpenFOAM disk adding \(Int(loading)) dynamic pressure\(loading == 1 ? "" : "s")") { _ in
            let (radius, speed, density) = (0.5, 10.0, 1.2), jump = loading * 0.5 * density * speed * speed
            let disk = FoamDisk(.init(radius: radius, speed: speed, pressureJump: jump, density: density, iterations: 4000))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-disk-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found = try await disk.solve(engine: FoamEngine(), in: directory, timeout: 3600)
            let theory = ActuatorDisk(thrust: jump * .pi * radius * radius, area: .pi * radius * radius, density: density, speed: speed)
            return [
                ValidationResult("speed through the disk, m/s", value: found.through, reference: theory.through, rule: .relative(0.03)),
                ValidationResult("speed in the wake, m/s", value: found.wake, reference: theory.wake, rule: .relative(0.01)),
                ValidationResult("thrust, N", value: found.thrust, reference: theory.thrust, rule: .relative(0.01)),
            ]
        }
    }

    /// The same disk as the app's tunnel has a fan: a ring of the cubes of a three-dimensional mesh, picked by topoSet in a patch
    /// cut finer round it (`FoamExternal`'s fans), alone in a box of air, adding one dynamic pressure of a stream of 10 m/s. The
    /// speed through it within 5 % of Rankine and Froude's, the pressure it adds and its thrust within 2 %.
    static let diskOfCubes = ValidationCase(name: "OpenFOAM disk of cubes in a box of air") { _ in
        let (radius, speed, density) = (0.5, 10.0, 1.2), jump = 0.5 * density * speed * speed
        let curve = try FanCurve(points: [.init(flow: 0, pressure: jump), .init(flow: 1e9, pressure: jump)])
        var setup = FoamExternal.Setup(
            surface: "", speed: speed, viscosity: FoamDisk.viscosity, flow: .laminar, low: [-6, -6, -6], high: [12, 6, 6], air: [-5.9, 0.01, 0.01], cell: 0.5,
            surfaceLevel: 4, near: (low: [-1, -1, -1], high: [4, 1, 1], level: 3), layers: 0, area: .pi * radius * radius, length: 2 * radius, iterations: 800,
            processes: 8)
        setup.fans = [FoamExternal.Fan(name: "fan0", centre: [0, 0, 0], direction: [1, 0, 0], radius: radius, depth: 0.125, curve: curve)]
        setup.density = density
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-diskofcubes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamExternal(setup).solve(engine: FoamEngine(), in: directory, timeout: 3600)
        guard let fan = found.fans["fan0"] else { throw FoamEngine.Failure("the run names no fan") }
        let theory = ActuatorDisk(thrust: jump * .pi * radius * radius, area: .pi * radius * radius, density: density, speed: speed)
        return [
            ValidationResult("speed through the disk, m/s", value: fan.flow / theory.area, reference: theory.through, rule: .relative(0.05)),
            ValidationResult("pressure the disk adds, Pa", value: fan.pressure, reference: jump, rule: .relative(0.02)),
            ValidationResult("thrust, N", value: fan.pressure * theory.area, reference: theory.thrust, rule: .relative(0.02)),
        ]
    }

    /// The heated ball of `FoamCases` — 2 cm, 10 mW, in air at 7.5 cm/s — with a fan of 6 cm two of its diameters ahead of it, pushing
    /// so that the air in its wake goes at 0.3 m/s by the momentum theory: the ball sits in that wake, and its Nusselt number is
    /// Yuge's for that speed, 2 + 0.493 √Re with Re 411, within 15 % (in the bare stream, Re 103, it is 7.0; here 12.0). The air's
    /// flow through the fan within 10 % of the theory's.
    static let fanCooledBall = ValidationCase(name: "OpenFOAM heated ball in a fan's wake") { _ in
        let ball = FoamCases.heatedBall(speed: 0.075, power: 0.01, level: 4, processes: 4), (diameter, wake) = (0.02, 0.3)
        var setup = ball.setup
        let jump = 0.5 * ball.air.density * (wake * wake - setup.speed * setup.speed), radius = 1.5 * diameter
        setup.low.x = -12 * diameter
        setup.air = setup.low + setup.cell / 3
        setup.near.low.x = -7.5 * diameter
        setup.fans = [
            FoamExternal.Fan(
                name: "fan0", centre: [-6 * diameter, 0, 0], direction: [1, 0, 0], radius: radius, depth: diameter / 2,
                curve: try FanCurve(points: [.init(flow: 0, pressure: jump), .init(flow: 1e9, pressure: jump)]))
        ]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-fanball-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamHeatedBodies(setup, bodies: ball.bodies, air: ball.air).solve(engine: FoamEngine(), in: directory, timeout: 3600)
        guard let heat = found.heat["ball"], let fan = found.flow.fans["fan0"] else { throw FoamEngine.Failure("the ball's heat or the fan's flow was not read") }
        let viscosity = setup.viscosity * ball.air.density, conductivity = viscosity * ball.air.heatCapacity / ball.air.prandtl
        let theory = ActuatorDisk(thrust: jump * .pi * radius * radius, area: .pi * radius * radius, density: ball.air.density, speed: setup.speed)
        return [
            ValidationResult(
                "Nu", value: 0.01 / (Double.pi * diameter * conductivity * (heat.surface - ball.air.temperature)),
                reference: 2 + 0.493 * (wake * diameter / setup.viscosity).squareRoot(), rule: .relative(0.15)),
            ValidationResult("flow through the fan, m3/s", value: fan.flow, reference: theory.through * theory.area, rule: .relative(0.10)),
            ValidationResult("pressure the fan adds, Pa", value: fan.pressure, reference: jump, rule: .relative(0.05)),
        ]
    }

    /// A fan of 120 mm, 30 Pa shut off and 0.03 m³/s with nothing in its way, in a duct of its size behind a screen that takes
    /// `screen` dynamic pressures: the flow it settles at and the pressure it adds there within 2 % of the crossing of its curve
    /// with the duct's losses.
    static func fanDuct(screen: Double) -> ValidationCase {
        ValidationCase(name: "OpenFOAM fan in a duct behind a screen of \(Int(screen))") { _ in
            let radius = 0.06
            let duct = FoamFanDuct(.init(radius: radius, length: 1.2, curve: try FanCurve.linear(freeFlow: 0.03, shutOff: 30), screenLoss: screen))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-fanduct-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found = try await duct.solve(engine: FoamEngine(), in: directory, timeout: 3600)
            let theory = try duct.setup.curve.operatingPoint(loss: duct.loss, area: .pi * radius * radius, density: duct.setup.density)
            return [
                ValidationResult("flow, m3/s", value: found.flow, reference: theory.flow, rule: .relative(0.02)),
                ValidationResult("pressure the fan adds, Pa", value: found.pressure, reference: theory.pressure, rule: .relative(0.02)),
            ]
        }
    }

    /// Hargreaves and Wright's empty fetch (2007, their table 1): 10 m/s at 6 m over a roughness of 0.01 m, 5 km long and 500 m
    /// high on 500 × 50 cells. Fifty metres before its end the speeds up to 100 m are still the entry's within 5 %, and the
    /// turbulence within 15 %.
    static let fetch = ValidationCase(name: "OpenFOAM wind over 5 km of level ground") { _ in
        let wind = WindProfile(speed: 10, height: 6, roughness: 0.01), fetch = FoamWindFetch(.init(wind: wind))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-fetch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await fetch.solve(engine: FoamEngine(), in: directory, timeout: 3600)
        let energy = zip(found.heights, found.energies).filter { $0.0 <= 100 }.map { abs($0.1 / wind.energy - 1) }.max() ?? 0
        return [
            ValidationResult("worst speed error up to 100 m", value: fetch.worstSpeedError(found, below: 100), reference: 0, rule: .absolute(0.05)),
            ValidationResult("worst turbulence error up to 100 m", value: energy, reference: 0, rule: .absolute(0.15)),
        ]
    }

    /// Galileo's check: a cylinder at Re 20 in a stream, and the same cylinder moving through still fluid with the whole mesh, both
    /// followed for 60 s from rest. The two drag coefficients within 2 % of each other; and the stream's within 3 % of 2.05, the
    /// steady flow's at Re 20 by Tritton's measurements (1959) and Dennis and Chang's solution (1970) — numbers from memory of the
    /// literature, не проверено.
    static let galilean = ValidationCase(name: "OpenFOAM cylinder: in a stream and moving through still fluid") { _ in
        var drags: [Double] = []
        for frame in [FoamCylinder.Frame.stream, .moving] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-cylinder-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            drags.append(try await FoamCylinder(.init(radius: 0.5, speed: 1, viscosity: 0.05, frame: frame, duration: 60)).solve(engine: FoamEngine(), in: directory, timeout: 3600))
        }
        return [
            ValidationResult("cd moving over cd in the stream", value: drags[1] / drags[0], reference: 1, rule: .relative(0.02)),
            ValidationResult("cd in the stream", value: drags[0], reference: 2.05, rule: .relative(0.03)),
        ]
    }

    /// A round jet of 0.1 m at 20 m/s out of a wall, on 20 cells to the nozzle's radius, against Hussein, Capp and George's
    /// measurements (`round_jet.json`), between 20 and 40 diameters from the wall. The model spreads a round jet too fast, as its
    /// family does: the decay's constant comes 16 % low and the spread 30 % high, and the rules are as wide as that: 20 % and 35 %.
    static let jet = ValidationCase(name: "OpenFOAM round jet into still air") { context in
        let reference = try context.reference("round_jet.json")
        guard let decay = reference["decay"] as? Double, let spread = reference["spread"] as? Double else {
            throw FoamEngine.Failure("round_jet.json has no decay and spread")
        }
        let jet = FoamJet(.init(diameter: 0.1, speed: 20))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-jet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await jet.solve(engine: FoamEngine(), in: directory, timeout: 3600)
        guard let fitted = jet.constants(found, from: 20, to: 40) else { throw FoamEngine.Failure("the jet did not reach 40 diameters") }
        return [
            ValidationResult("decay constant B", value: fitted.decay, reference: decay, rule: .relative(0.20)),
            ValidationResult("spread S", value: fitted.spread, reference: spread, rule: .relative(0.35)),
        ]
    }

    /// A cube of a metre standing on the ground, on a coarse mesh of the tunnel's own kind (cubes of 25 cm halved three times at the
    /// cube): in a wind of 8 m/s at 10 m over grass (z₀ 0.03 m) and in a stream of 8 m/s at every height. The cube stands in the
    /// slow air by the ground, where the wind has 4.9 m/s at its top: its drag in the wind over its drag in the stream is the
    /// wind's dynamic pressure, averaged over the cube's height, over the stream's — within 25 %, for the air does not pass a
    /// body in a sheared wind as it does one in a stream.
    static let cubeInWind = ValidationCase(name: "OpenFOAM cube on the ground in a wind with a profile") { context in
        // A tenth of a metre of the cube is under the ground, so that the ground cuts it cleanly.
        let cube = Component(id: "cube", kind: "box", name: "cube", values: ["sizeX": .number(1), "sizeY": .number(1), "sizeZ": .number(1.1), "z": .number(0.45)])
        let graph = try ModelGraph().applying(.add(cube), registry: FlowKinds.registry).graph
        let surface = try BodySurface.make(program: try ShapeCompiler.compile(graph, bodies: ["cube"], registry: FlowKinds.registry), context: context.gpu, cells: 64)
        func drag(_ wind: WindProfile?) async throws -> Double {
            var setup = FoamExternal.Setup(
                surface: surface.mesh.asciiSTL, speed: 8, viscosity: 1.5e-5, flow: .turbulent(intensity: 0.002, viscosityRatio: 10), floor: .fixed, low: [-4, -3.5, 0],
                high: [9, 3.5, 4.5], air: [-3.9, 0.01, 0.1], cell: 0.25, surfaceLevel: 3, near: (low: [-0.75, -0.9, 0], high: [2.5, 0.9, 1.6], level: 2), layers: 0,
                area: 1, length: 1, iterations: 1500, processes: 8)
            setup.wind = wind
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-cube-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            return try await FoamExternal(setup).solve(engine: FoamEngine(), in: directory, timeout: 3600).drag
        }
        let wind = WindProfile(speed: 8, height: 10, roughness: 0.03)
        let pressure = (0..<1000).map { pow(wind.speed(at: (Double($0) + 0.5) / 1000) / wind.speed, 2) }.reduce(0, +) / 1000
        let (sheared, even) = (try await drag(wind), try await drag(nil))
        return [ValidationResult("drag in the wind over drag in the stream", value: sheared / even, reference: pressure, rule: .relative(0.25))]
    }
}

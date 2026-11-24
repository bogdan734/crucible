import CrucibleCore
import Foundation

/// The OpenFOAM checks against measurement: a sphere at Re 100, fast; the NACA 0012 at 0° and 10°, half an hour each; the Ahmed body
/// at 25° and 35°, an hour or more each; the heated cavity against its benchmark, the power-law fluid against its exact profile, the
/// collapsing water column against Martin and Moyce, the channel heated through its wall against the exact Nusselt number and the
/// heated ball, alone and in the app's tunnel, in air against Yuge's measurements and in water, and a braked tank of water against
/// the linear theory of waves, minutes (S8).
enum FoamCases {
    /// D 0.1 m at 1 m/s in air of ν 1e-3 m²/s: Re 100, Cd 1.093 by Schiller and Naumann's fit to the standard drag curve.
    static let sphereRe100 = ValidationCase(name: "OpenFOAM sphere Re 100") { _ in
        let diameter = 0.1
        let setup = FoamExternal.Setup(
            surface: FoamSurface.sphere(radius: diameter / 2, subdivisions: 4), speed: 1, viscosity: 1e-3, flow: .laminar,
            low: [-5 * diameter, -6 * diameter, -6 * diameter], high: [15 * diameter, 6 * diameter, 6 * diameter], air: [-4 * diameter, 1e-3, 1e-3],
            cell: diameter / 3, surfaceLevel: 3, near: (low: [-diameter, -diameter, -diameter], high: [4 * diameter, diameter, diameter], level: 2), layers: 0,
            area: Double.pi / 4 * diameter * diameter, length: diameter, iterations: 600, processes: 8)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-sphere-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await FoamExternal(setup).solve(engine: FoamEngine(), in: directory, timeout: 900)
        return [ValidationResult("cd", value: found.drag, reference: 24.0 / 100 * (1 + 0.15 * pow(100, 0.687)), rule: .relative(0.03))]
    }

    /// The NACA 0012 at `degrees`, Re 6 million, on a C-grid of 2 × (96 + 160) × 160 cells, the wall's first cell 1.5e-6 chords
    /// out: lift and drag against Ladson's tripped sets, the mean of the 80, 120 and 180 grit sets each interpolated to the angle.
    /// Ladson's tunnel ran at Mach 0.15 and our air is incompressible, so our lift is raised by Prandtl and Glauert's 1/√(1 − M²),
    /// 1.1 %; at 0° the lift is nought by symmetry and only the drag is checked. Near stall SST drags high: NASA's CFL3D with it
    /// gives 0.0222 at 15° against Ladson's 0.0179 (+24 %, tmbwg.github.io/turbmodels/naca0012_val_sst.html), so the drag's
    /// tolerance there is wider. The run's directory is kept in the temporary folder.
    static func naca0012(degrees: Double, dragTolerance: Double = 0.10) -> ValidationCase {
        ValidationCase(name: "OpenFOAM NACA 0012 \(Int(degrees))°") { context in
            let reference = try context.reference("ladson1988_naca0012.json")
            let sets = try ["grit80", "grit120", "grit180"].map { name -> [[Double]] in
                guard let rows = reference[name] as? [[Double]] else { throw FoamEngine.Failure("ladson1988_naca0012.json has no \(name)") }
                return rows.sorted { $0[0] < $1[0] }
            }
            func measured(_ column: Int) throws -> Double {
                try sets.map { rows in
                    guard let upper = rows.firstIndex(where: { $0[0] >= degrees }), upper > 0 else {
                        throw FoamEngine.Failure("Ladson measured nothing round \(degrees)°")
                    }
                    let (a, b) = (rows[upper - 1], rows[upper])
                    return a[column] + (b[column] - a[column]) * (degrees - a[0]) / (b[0] - a[0])
                }.reduce(0, +) / Double(sets.count)
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-naca\(Int(degrees))")
            try? FileManager.default.removeItem(at: directory)
            let setup = FoamAirfoil.Setup(
                thickness: 0.12, angle: degrees, reynolds: 6e6, surface: 160, wake: 96, normal: 160, wall: 1.5e-6, iterations: 6000, processes: 8)
            let found = try await FoamAirfoil(setup).solve(engine: FoamEngine(), in: directory, timeout: 4 * 3600)
            let drag = ValidationResult("cd", value: found.drag, reference: try measured(2), rule: .relative(dragTolerance))
            guard degrees != 0 else { return [drag] }
            let lift = found.lift / (1 - 0.15 * 0.15).squareRoot()
            return [ValidationResult("cl at Mach 0.15", value: lift, reference: try measured(1), rule: .relative(0.03)), drag]
        }
    }

    /// Air in the square cavity heated on one side at `rayleigh`, on `cells` × `cells` cells: the hot wall's mean Nusselt number
    /// against de Vahl Davis's benchmark, within 3 %; the run's directory is kept in the temporary folder.
    static func convection(rayleigh: Double, cells: Int) -> ValidationCase {
        let key = "1e\(Int(log10(rayleigh).rounded()))"
        return ValidationCase(name: "OpenFOAM heated cavity Ra \(key)") { context in
            let reference = try context.reference("devahldavis1983.json")
            guard let nusselt = reference["nusselt"] as? [String: Any], let expected = nusselt[key] as? Double else {
                throw FoamEngine.Failure("devahldavis1983.json has no Nusselt number for Ra \(key)")
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-convection-\(key)")
            try? FileManager.default.removeItem(at: directory)
            let found = try await FoamConvection.solve(engine: FoamEngine(), rayleigh: rayleigh, cells: cells, in: directory)
            return [ValidationResult("Nu of the hot wall", value: found.hot, reference: expected, rule: .relative(0.03))]
        }
    }

    /// The power-law fluid of flow behaviour index `index` between plates, on `cells` cells across: its profile against the exact one,
    /// within 2 % of the centre line's speed everywhere.
    static func powerLaw(index: Double, cells: Int) -> ValidationCase {
        ValidationCase(name: "OpenFOAM power-law fluid n \(index)") { _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-power-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let profile = try await FoamPowerLaw.solve(engine: FoamEngine(), index: index, cells: cells, in: directory)
            let top = FoamPowerLaw.exact(y: 0.5, index: index)
            let worst = profile.map { abs($0.u - FoamPowerLaw.exact(y: $0.y, index: index)) / top }.max() ?? .infinity
            return [ValidationResult("worst u off the exact profile, of the centre line's", value: worst, reference: 0, rule: .absolute(0.02))]
        }
    }

    /// Martin and Moyce's collapsing column on `cellsPerA` cells to its width: T where the surge front reaches each of their Z past
    /// 1.44 and up to 7, shifted as theirs, within 5 % of their mean at the worst of them.
    static func damBreak(cellsPerA: Int) -> ValidationCase {
        ValidationCase(name: "OpenFOAM collapsing water column") { context in
            let reference = try context.reference("martinmoyce1952.json")
            guard let rows = reference["front"] as? [[Double]] else { throw FoamEngine.Failure("martinmoyce1952.json has no front") }
            let measured = rows.filter { $0[0] > 1.44 && $0[0] <= 7 }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-dam-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let curve = try await FoamDamBreak.solve(engine: FoamEngine(), cellsPerA: cellsPerA, in: directory)
            let ours = FoamDamBreak.normalized(curve, at: measured.map { $0[0] })
            guard ours.count == measured.count else { throw FoamEngine.Failure("the front reached \(ours.count) of the \(measured.count) places measured") }
            let worst = zip(ours, measured).map { abs($0.time / $1[1] - 1) }.max() ?? .infinity
            return [ValidationResult("worst T off theirs, Z 1.67 to 7", value: worst, reference: 0, rule: .absolute(0.05))]
        }
    }

    /// Air between plates heated evenly through a plastic wall, on `cellsAcross` cells from the axis to the wall: half way along, the
    /// Nusselt number against the exact 140/17 of the fully developed laminar flow and the drop across the wall against q t / k, within 1 %.
    static func heatedChannel(cellsAcross: Int) -> ValidationCase {
        ValidationCase(name: "OpenFOAM channel heated through its wall") { _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-channel-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found = try await FoamHeatedChannel.solve(engine: FoamEngine(), cellsAcross: cellsAcross, in: directory)
            let drop = FoamHeatedChannel.flux * FoamHeatedChannel.wallThickness / FoamHeatedChannel.wallConductivity
            return [
                ValidationResult("Nu half way along", value: found.nusselt, reference: 140.0 / 17, rule: .relative(0.01)),
                ValidationResult("drop across the wall, K", value: found.wallDrop, reference: drop, rule: .relative(0.01)),
            ]
        }
    }

    /// An aluminium ball r 1 cm giving off `power` W in air at 15 °C (ν 1.46e-5 m²/s) at `speed`, alone in a box 5 diameters ahead, 12
    /// behind and 4 to each side, cubes of half a diameter halved `level` times on its surface and two less round it.
    static func heatedBall(speed: Double, power: Double, level: Int, flow: FoamExternal.Flow = .laminar, processes: Int = 1, iterations: Int = 600) -> FoamHeatedBodies {
        let diameter = 0.02, cell = diameter / 2
        let low = SIMD3(-5 * diameter, -4 * diameter, -4 * diameter), high = SIMD3(12 * diameter, 4 * diameter, 4 * diameter)
        let setup = FoamExternal.Setup(
            surface: "", speed: speed, viscosity: 1.789e-5 / 1.225, flow: flow, low: low, high: high, air: low + cell / 3, cell: cell,
            surfaceLevel: level, near: (low: SIMD3(-1.5, -1.2, -1.2) * diameter, high: SIMD3(4, 1.2, 1.2) * diameter, level: level - 2), layers: 0,
            area: Double.pi / 4 * diameter * diameter, length: diameter, iterations: iterations, processes: processes)
        return FoamHeatedBodies(
            setup, bodies: [.init(name: "ball", surface: FoamSurface.sphere(radius: diameter / 2, subdivisions: 5), conductivity: 200, power: power)],
            air: .init(temperature: 288.15, density: 1.225, heatCapacity: 1005, prandtl: 0.71))
    }

    /// The heated aluminium ball at Re 102.7 on cubes halved `level` times at its surface, on four processes: its Nusselt number
    /// against Yuge's measured 2 + 0.493 √Re (1960, eq. 5 of Will, Kruyt and Venner 2017), within 5 %, and all its 10 mW gone into the
    /// air, within 1 %.
    static func ballHeat(level: Int) -> ValidationCase {
        ValidationCase(name: "OpenFOAM heated ball Re 103") { _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-ball-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found = try await heatedBall(speed: 0.075, power: 0.01, level: level, processes: 4).solve(engine: FoamEngine(), in: directory, timeout: 3600)
            guard let heat = found.heat["ball"] else { throw FoamEngine.Failure("the ball's heat was not read") }
            let conductivity = 1.789e-5 * 1005 / 0.71, reynolds = 0.075 * 0.02 * 1.225 / 1.789e-5
            return [
                ValidationResult("Nu", value: 0.01 / (Double.pi * 0.02 * conductivity * (heat.surface - 288.15)), reference: 2 + 0.493 * reynolds.squareRoot(), rule: .relative(0.05)),
                ValidationResult("heat into the air, W", value: heat.toAir, reference: 0.01, rule: .relative(0.01)),
            ]
        }
    }

    /// The same ball r 1 cm, 10 mW and 200 W/(m K), in the app's tunnel at 0.075 m/s and 15 °C as a person builds it in the model, on
    /// four processes: Nu = P / (π D k (T − T∞)) of its hottest point within 5 % of Yuge's 2 + 0.493 √Re, the 10 mW into the air
    /// within 1 %.
    static let tunnelBallHeat = ValidationCase(name: "OpenFOAM heated ball in the tunnel") { context in
        var graph = ModelGraph()
        for component in [
            Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel", values: ["speed": .number(0.075), "road": .choice("none")]),
            Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel", values: ["radius": .number(0.01), "heat": .number(0.01), "conductivity": .number(200)]),
        ] { graph = try graph.applying(.add(component), registry: FlowKinds.registry).graph }
        let result = try await FoamTunnelSimulation(context: context.gpu, processes: 4).run(graph, target: "tunnel", fidelity: .reference) { _ in }
        guard let hottest = result.metrics["hottest"]?.value, let heat = result.metrics["heat"]?.value, let reynolds = result.metrics["reynolds"]?.value else {
            throw FoamEngine.Failure("the tunnel told no heat: \(result.metrics.keys.sorted())")
        }
        let air = Air(temperature: 288.15, pressure: 101_325)
        return [
            ValidationResult("Nu", value: 0.01 / (Double.pi * 0.02 * air.conductivity * (hottest - 288.15)), reference: 2 + 0.493 * reynolds.squareRoot(), rule: .relative(0.05)),
            ValidationResult("heat into the air, W", value: heat, reference: 0.01, rule: .relative(0.01)),
        ]
    }

    /// Water 0.5 m deep in a tank 1 m long and 0.8 m high, braked at a fiftieth of g for 6 s, on `cells` cells along it (`FoamTank`):
    /// the first standing wave takes the 1.182 s of the linear theory of waves, ω² = g k tanh(k h), and swings about the slope the
    /// braking sets, whose share of that wave is −4 L a / (π² g); the walls are pushed, on average over whole swings, by the water's
    /// mass times the braking. Each within 1 %.
    static func brakedTank(cells: Int) -> ValidationCase {
        ValidationCase(name: "OpenFOAM braked tank") { _ in
            let (gravity, braking) = (9.80665, 9.80665 / 50)
            let setup = FoamTank.Setup(
                length: 1, height: 0.8, level: 0.5, liquid: .init(density: 998.2, viscosity: 1.0034e-6), air: .init(density: 1.204, viscosity: 1.516e-5),
                gravity: gravity, motion: .brake(braking), duration: 6, cells: cells, writes: 240)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-tank-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let found = try await FoamTank(setup).solve(engine: FoamEngine(), in: directory, timeout: 1800)
            let wave = found.depths.map { FoamTank.mode($0, number: 1) }
            guard let period = FoamTank.period(times: found.times, values: wave) else { throw FoamEngine.Failure("the tank's surface did not swing twice") }
            // Whole swings only, so the means are the middles of the swings.
            let end = Double(Int(6 / period)) * period
            let swung = zip(found.times, wave).filter { $0.0 <= end }.map(\.1)
            let pushes = found.force.filter { $0.time <= end }
            guard let first = pushes.first, let last = pushes.last, last.time > first.time else { throw FoamEngine.Failure("the tank's run wrote no forces") }
            let push = zip(pushes, pushes.dropFirst()).reduce(0) { $0 + ($1.0.value + $1.1.value) / 2 * ($1.1.time - $1.0.time) } / (last.time - first.time)
            return [
                ValidationResult("first wave, s", value: period, reference: FoamTank.wavePeriod(number: 1, length: 1, depth: 0.5, gravity: gravity), rule: .relative(0.01)),
                ValidationResult("wave's middle, m", value: swung.reduce(0, +) / Double(swung.count), reference: -4 * braking / (Double.pi * Double.pi * gravity), rule: .relative(0.01)),
                ValidationResult("mean push, N/m", value: push, reference: 998.2 * 0.5 * braking, rule: .relative(0.01)),
            ]
        }
    }

    /// The same ball in the tunnel filled with water at 20 °C, at the 5.15 mm/s that keep Re 102.7, giving off 1 W: the flow knows
    /// only the Reynolds number, so its drag coefficient is within 5 % of Schiller and Naumann's fit as in air, and the drag in newtons
    /// is that at water's density; the heat into the water within 1 %; Nu within 15 % of Whitaker's 2 + (0.4 √Re + 0.06 Re^⅔) Pr^0.4
    /// (as Will, Kruyt and Venner 2017 give it), a fit whose own scatter is 30 %.
    static let tunnelBallInWater = ValidationCase(name: "OpenFOAM heated ball in the tunnel's water") { context in
        let water = try TunnelMedium.water.fluid(temperature: 293.15, pressure: 101_325)
        let speed = 102.7 * water.kinematicViscosity / 0.02
        var graph = ModelGraph()
        for component in [
            Component(
                id: "tunnel", kind: "wind_tunnel", name: "tunnel",
                values: ["speed": .number(speed), "road": .choice("none"), "medium": .choice("water"), "temperature": .number(293.15)]),
            Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel", values: ["radius": .number(0.01), "heat": .number(1), "conductivity": .number(200)]),
        ] { graph = try graph.applying(.add(component), registry: FlowKinds.registry).graph }
        let result = try await FoamTunnelSimulation(context: context.gpu, processes: 4).run(graph, target: "tunnel", fidelity: .reference) { _ in }
        guard let hottest = result.metrics["hottest"]?.value, let heat = result.metrics["heat"]?.value, let reynolds = result.metrics["reynolds"]?.value,
            let cd = result.metrics["cd"]?.value, let drag = result.metrics["drag"]?.value, let area = result.metrics["frontalArea"]?.value
        else { throw FoamEngine.Failure("the tunnel told no heat or drag: \(result.metrics.keys.sorted())") }
        let whitaker = 2 + (0.4 * reynolds.squareRoot() + 0.06 * pow(reynolds, 2.0 / 3)) * pow(water.prandtl, 0.4)
        return [
            ValidationResult("Re", value: reynolds, reference: 102.7, rule: .relative(0.005)),
            ValidationResult("cd", value: cd, reference: 24 / reynolds * (1 + 0.15 * pow(reynolds, 0.687)), rule: .relative(0.05)),
            ValidationResult("drag, N", value: drag, reference: cd * 0.5 * water.density * speed * speed * area, rule: .relative(1e-6)),
            ValidationResult("heat into the water, W", value: heat, reference: 1, rule: .relative(0.01)),
            ValidationResult("Nu", value: 1 / (Double.pi * 0.02 * water.conductivity * (hottest - 293.15)), reference: whitaker, rule: .relative(0.15)),
        ]
    }

    /// The mean Nusselt number of a smooth ball in a quiet stream of air at `reynolds` by three sets of measurements, as Will, Kruyt and
    /// Venner 2017 give them (their eqs. 5, 7 and 15): Yuge's 2 + 0.300 Re^0.57, Raithby and Eckert's 2 + 0.21 Re^0.61 and their own
    /// 2 + 0.493 √Re + 0.00111 Re, all three holding from 7800 to 52 000 and differing among themselves by up to 14 %.
    static func measuredBallNusselt(reynolds: Double) -> Double {
        (2 + 0.300 * pow(reynolds, 0.57) + 2 + 0.21 * pow(reynolds, 0.61) + 2 + 0.493 * reynolds.squareRoot() + 0.00111 * reynolds) / 3
    }

    /// The heated aluminium ball in turbulent air (Menter's SST, Jayatilleke's wall function for its heat) at `reynolds`, on cubes of a
    /// 64th of the diameter at its surface, 1500 iterations on four processes: its Nusselt number within 10 % of the measurements' mean,
    /// and its 1 W into the air within 1 %.
    static func turbulentBallHeat(reynolds: Double, level: Int = 5) -> ValidationCase {
        // 10 W, so that the ball is some 40 K above the air at Re 50 000: at 36.5 m/s the air stopped on the ball is itself 0.7 K warmer
        // (U² / 2 cp), which against the 4 K of 1 W would pass for a tenth less heat transfer.
        let power = 10.0
        return ValidationCase(name: "OpenFOAM heated ball Re \(Int(reynolds))") { _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-ball-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let ball = heatedBall(
                speed: reynolds * 1.789e-5 / 1.225 / 0.02, power: power, level: level, flow: .turbulent(intensity: 0.002, viscosityRatio: 10), processes: 4,
                iterations: 1500)
            let found = try await ball.solve(engine: FoamEngine(), in: directory, timeout: 6 * 3600)
            guard let heat = found.heat["ball"] else { throw FoamEngine.Failure("the ball's heat was not read") }
            let conductivity = 1.789e-5 * 1005 / 0.71
            return [
                ValidationResult(
                    "Nu", value: power / (Double.pi * 0.02 * conductivity * (heat.surface - 288.15)), reference: measuredBallNusselt(reynolds: reynolds), rule: .relative(0.10)),
                ValidationResult("heat into the air, W", value: heat.toAir, reference: power, rule: .relative(0.01)),
            ]
        }
    }

    /// The Ahmed body's drag without its stilts against Ahmed 1984, within `tolerance`; the run's directory is kept in the
    /// temporary folder for a look at its logs.
    static func ahmed(degrees: Int, tolerance: Double) -> ValidationCase {
        ValidationCase(name: "OpenFOAM Ahmed body \(degrees)°") { context in
            let reference = try context.reference("ahmed1984.json")
            guard let drag = reference["drag"] as? [String: Any], let slant = drag["slant\(degrees)"] as? [String: Any], let cd = slant["cd"] as? Double else {
                throw FoamEngine.Failure("ahmed1984.json has no cd for \(degrees)°")
            }
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-ahmed\(degrees)")
            try? FileManager.default.removeItem(at: directory)
            let found = try await FoamAhmed.drag(degrees: Double(degrees), processes: 10, iterations: 3000, in: directory)
            return [
                ValidationResult("cd", value: found.drag, reference: cd, rule: .relative(tolerance)),
                ValidationResult("cd swing over the last tenth", value: found.dragSwing, reference: 0.005, rule: .absolute(0.005)),
            ]
        }
    }
}

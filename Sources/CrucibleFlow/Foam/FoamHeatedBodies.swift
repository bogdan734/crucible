import Foundation
import simd

/// Air past solids of which some give off heat, steady: the box and snappyHexMesh of `FoamExternal`, each heated body cut out as a
/// zone that splitMeshRegions makes a region of its own, and OpenFOAM's chtMultiRegionSimpleFoam solving the air's flow and heat with
/// the bodies' conduction, joined at their surfaces so that temperature and flux are the same on both sides. The air keeps its density,
/// so nothing rises; a body gives off its power from its whole volume. The air's region is splitMeshRegions' `domain0`.
public struct FoamHeatedBodies: Sendable {
    /// A heated body: its region's name (a letter, then letters and digits), its surface as an ASCII STL in m, its conductivity in
    /// W/(m K) and the power it gives off in W.
    public struct Body: Sendable, Equatable {
        public var name: String
        public var surface: String
        public var conductivity: Double
        public var power: Double

        public init(name: String, surface: String, conductivity: Double, power: Double) {
            (self.name, self.surface, self.conductivity, self.power) = (name, surface, conductivity, power)
        }
    }

    /// The air far ahead: temperature K, density kg/m³, heat capacity J/(kg K) and Prandtl number; its viscosity is the setup's.
    public struct Air: Sendable, Equatable {
        public var temperature: Double
        public var density: Double
        public var heatCapacity: Double
        public var prandtl: Double

        public init(temperature: Double, density: Double, heatCapacity: Double, prandtl: Double) {
            (self.temperature, self.density, self.heatCapacity, self.prandtl) = (temperature, density, heatCapacity, prandtl)
        }
    }

    /// What a heated body came to: the heat that left it for the air in W, the mean temperature of its surface and its hottest
    /// temperature, K.
    public struct Heat: Sendable, Equatable {
        public var toAir: Double
        public var surface: Double
        public var hottest: Double
    }

    public struct Result: Sendable, Equatable {
        public var flow: FoamExternal.Result
        /// By body name.
        public var heat: [String: Heat]
    }

    public let setup: FoamExternal.Setup
    public let bodies: [Body]
    public let air: Air

    public init(_ setup: FoamExternal.Setup, bodies: [Body], air: Air) { (self.setup, self.bodies, self.air) = (setup, bodies, air) }

    /// The flat cells laid on a heated body's faces, on the air's side, when the air is turbulent: how many, each `expansion` times as
    /// thick as the one below, and the outermost's thickness over a surface cell's. On a body in a stream the heat crosses a laminar
    /// layer of air some L / √Re thick however turbulent the stream (at a ball's front L / (1.15 √Re)), and no wall function stands
    /// for it: the first cell is a tenth of that, L / (10 √Re), so the layer has cells enough across it, and the stack is as many
    /// cells as fit in one surface cell's thickness (a thicker stack squeezes the mesh round it until snappyHexMesh gives the layers
    /// up). In laminar air (low Re) the surface cells do.
    static func wallLayers(_ setup: FoamExternal.Setup) -> (count: Int, expansion: Double, outermost: Double)? {
        guard case .turbulent = setup.flow else { return nil }
        let expansion = 1.3, reynolds = setup.speed * setup.length / setup.viscosity, cell = setup.cell / pow(2, Double(setup.surfaceLevel))
        // No flatter than 1 to 100: snappyHexMesh's own check of a cell's shape (minDeterminant 0.001) gives up layers past some 1 to 160.
        // Nor thinner than the faces under it are warped: a square face of side h snapped to a surface curved with radius L / 2 bulges
        // h² / (4 L), and a cell thinner than three bulges folds through itself (its face-decomposition tetrahedra turn inside out).
        let warped = 0.75 * cell * cell / setup.length
        let first = min(max(setup.length / (10 * reynolds.squareRoot()), cell / 100, warped), 0.3 * cell)
        let count = min(20, max(3, Int((log(1 + cell * (expansion - 1) / first) / log(expansion)).rounded(.down))))
        return (count, expansion, first * pow(expansion, Double(count - 1)) / cell)
    }

    /// The layers' entries for snappyHexMesh, on both sides of each body's faces (the zone's name, and the name with `_slave`). The
    /// air's side is the one that needs them; laid on that side alone they are all given up, since across the zone's faces a cell 9 µm
    /// thick would then meet a whole cell of the body, and snappyHexMesh counts a face that far from the middle of its two cells
    /// (minFaceWeight 0.05) as broken. With the same layers inside the body the faces lie midway.
    var zoneLayers: String {
        guard let layers = Self.wallLayers(setup) else { return "" }
        let entry = "nSurfaceLayers \(layers.count); expansionRatio \(layers.expansion); finalLayerThickness \(layers.outermost); minThickness 0.01;"
        return bodies.map { "\($0.name) { \(entry) } \($0.name)_slave { \(entry) }" }.joined(separator: " ")
    }

    /// Meshes, splits and solves the case in `directory`; `progress` hears 0 to 0.3 while it is meshed and on to 1 with the
    /// solver's iterations.
    public func solve(
        engine: FoamEngine, in directory: URL, timeout: TimeInterval, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> Result {
        try caseFiles().write(to: directory)
        _ = try await engine.run("blockMesh", in: directory, timeout: 300)
        _ = try await engine.run("surfaceFeatureExtract", in: directory, timeout: 300)
        progress(0.05)
        _ = try await engine.run("snappyHexMesh", ["-overwrite"], in: directory, timeout: timeout)
        let check = try await engine.run("checkMesh", in: directory, timeout: 300)
        _ = try await engine.run("splitMeshRegions", ["-cellZones", "-overwrite"], in: directory, timeout: 600)
        try regionFiles().write(to: directory)
        // The fans stand in the air's region, whose solver carries the density itself; their sources go beside the air's limits.
        let sources = try await FoamExternal(setup).placeFans(engine: engine, in: directory, region: "domain0", beside: airLimits, density: 1)
        progress(0.3)
        let solver = "chtMultiRegionSimpleFoam", iterations = Double(setup.iterations)
        let log = directory.appendingPathComponent(setup.processes > 1 ? "log.mpirun" : "log.\(solver)")
        let watching = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                if let done = FoamExternal.lastIteration(in: log) { progress(0.3 + 0.7 * min(Double(done) / iterations, 1)) }
            }
        }
        defer { watching.cancel() }
        let said: String
        if setup.processes > 1 {
            _ = try await engine.run("decomposePar", ["-allRegions", "-force"], in: directory, timeout: 600)
            said = try await engine.run("mpirun", ["-np", "\(setup.processes)", solver, "-parallel"], in: directory, timeout: timeout)
        } else {
            said = try await engine.run(solver, in: directory, timeout: timeout)
        }
        watching.cancel()
        await watching.value
        progress(1)
        // A function object writes its table under postProcessing/<region>/<name>/<start time>/; the run starts at 0.
        func table(_ path: String) throws -> String {
            let folder = directory.appendingPathComponent("postProcessing/\(path)/0")
            let file = try FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.hasSuffix(".dat") }
            guard let file else { throw FoamEngine.Failure("the solver wrote no table in \(path)") }
            return try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        }
        var flow = try FoamExternal.result(coefficients: try table("domain0/coefficients"), check: check, log: said, pressure: "p_rgh")
        flow.fans = try FoamExternal.fanResults(sources, in: directory, processes: setup.processes, region: "domain0")
        var heat: [String: Heat] = [:]
        for body in bodies {
            heat[body.name] = Heat(
                toAir: try Self.last(try table("domain0/heat\(body.name)")),
                surface: try Self.last(try table("\(body.name)/surface\(body.name)")), hottest: try Self.last(try table("\(body.name)/hottest\(body.name)")))
        }
        return Result(flow: flow, heat: heat)
    }

    /// The first iterations from air at full speed everywhere, the thin cells at the wall included, can throw the temperature far
    /// below zero and stop the solver ("Negative initial temperature"): it is held within half and ten times the far air's until
    /// the flow settles, and at the end nothing is near the limits.
    var airLimits: String {
        "limitT { type limitTemperature; active yes; selectionMode all; min \(air.temperature / 2); max \(air.temperature * 10); }"
    }

    /// The last number of the last row of a table a function object wrote.
    static func last(_ table: String) throws -> Double {
        guard let row = table.split(separator: "\n").last(where: { !$0.hasPrefix("#") && !$0.allSatisfy(\.isWhitespace) }),
              let value = row.split(whereSeparator: \.isWhitespace).last.flatMap({ Double($0) })
        else { throw FoamEngine.Failure("a table has no rows of numbers") }
        return value
    }
}

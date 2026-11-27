import Foundation
import simd

/// Fans in the tunnel's air. Each is a ring of cells that push the air along the fan's axis by its curve (`FoamFanSource`): the
/// cells whose middles lie in the ring, picked by topoSet once the mesh is made, in a patch of the mesh cut as finely as the fan
/// needs. The ring of cubes is not quite the ring asked for, so the push is spread over the thickness the picked cubes have in
/// all — their volume over the ring's area — and the fan adds its curve's pressure whatever the cubes made of the ring. Where a
/// body's finer cells reach into the ring they count as whole cubes, and the fan pushes a little less than its curve.
extension FoamExternal {
    public struct Fan: Sendable, Equatable {
        public var name: String
        /// The middle of the ring, m, and the way it blows, a unit vector.
        public var centre: SIMD3<Double>
        public var direction: SIMD3<Double>
        /// m: the blades' outer radius, the hub's, and the ring's thickness along its axis.
        public var radius: Double
        public var hub: Double
        public var depth: Double
        /// Pa the fan adds against m³/s through it.
        public var curve: FanCurve

        public init(name: String, centre: SIMD3<Double>, direction: SIMD3<Double>, radius: Double, hub: Double = 0, depth: Double, curve: FanCurve) {
            (self.name, self.centre, self.direction, self.radius, self.hub, self.depth, self.curve) = (name, centre, direction, radius, hub, depth, curve)
        }

        /// m² the blades sweep.
        public var area: Double { .pi * (radius * radius - hub * hub) }
    }

    /// What a fan settled at: m³/s through it and Pa it adds there.
    public struct FanResult: Sendable, Equatable {
        public var flow: Double
        public var pressure: Double
    }

    /// How many times the background cubes are halved where `fan` stands: until 32 fit across its diameter and 4 through its depth,
    /// but no finer than the bodies' surface.
    func level(of fan: Fan) -> Int {
        let wanted = min(2 * fan.radius / 32, fan.depth / 4)
        // A hair under, so that cubes that are just fine enough are not halved once more for a rounding.
        return min(setup.surfaceLevel, max(0, Int((log2(setup.cell / wanted) - 1e-9).rounded(.up))))
    }

    /// snappyHexMesh's entries for the patches of fine cells: a cylinder round each fan, three of its cells wider than the ring and
    /// longer at both ends; its geometry and its refinement.
    var fanGeometry: String {
        setup.fans.map { fan in
            let margin = 3 * setup.cell / pow(2, Double(level(of: fan))), half = fan.direction * (fan.depth / 2 + margin)
            return "\(fan.name)Air { type searchableCylinder; point1 \(Self.text(fan.centre - half)); point2 \(Self.text(fan.centre + half)); radius \(fan.radius + margin); }"
        }.joined(separator: " ")
    }

    var fanRefinement: String { setup.fans.map { "\($0.name)Air { mode inside; levels ((1e15 \(level(of: $0)))); }" }.joined(separator: " ") }

    /// topoSet's dictionary: for each fan the cells in its ring as a zone, and the faces round them as another.
    var fanSets: String {
        let actions = setup.fans.map { fan in
            let half = fan.direction * (fan.depth / 2)
            return """
                { name \(fan.name); type cellSet; action new; source cylinderToCell; point1 \(Self.text(fan.centre - half)); point2 \(Self.text(fan.centre + half)); radius \(fan.radius); innerRadius \(fan.hub); }
                { name \(fan.name); type cellZoneSet; action new; source setToCellZone; set \(fan.name); }
                { name \(fan.name)Faces; type faceSet; action new; source cellToFace; set \(fan.name); option outside; }
                { name \(fan.name)Faces; type faceZoneSet; action new; source setToFaceZone; faceSet \(fan.name)Faces; }
                """
        }
        return "actions\n(\n\(actions.joined(separator: "\n"))\n);"
    }

    /// Picks each fan's cells in the mesh at `directory`, or in its region `region`, and writes the fans' sources into the options
    /// there after `beside`, the entries the options have already. `density` is the air's for a solver that works per unit of
    /// density, 1 for one that carries the density itself. Without fans nothing is done.
    func placeFans(engine: FoamEngine, in directory: URL, region: String? = nil, beside: String = "", density: Double) async throws -> [FoamFanSource] {
        guard !setup.fans.isEmpty else { return [] }
        let system = "system/" + (region.map { $0 + "/" } ?? "")
        var sets = FoamCase()
        sets.add(system + "topoSetDict", fanSets)
        try sets.write(to: directory)
        let sources = try fanSources(sets: try await engine.run("topoSet", region.map { ["-region", $0] } ?? [], in: directory, timeout: 600), density: density)
        var options = FoamCase()
        options.add(system + "fvOptions", ([beside] + sources.map(\.entry)).filter { !$0.isEmpty }.joined(separator: "\n"))
        try options.write(to: directory)
        return sources
    }

    /// The fans' sources once topoSet has said how many cells it put in each ring: the push is spread over the thickness those
    /// cubes have in all. A fan that got no cells is a failure: it stands outside the air, or inside a body.
    func fanSources(sets log: String, density: Double) throws(FoamEngine.Failure) -> [FoamFanSource] {
        var sources: [FoamFanSource] = []
        for fan in setup.fans {
            let marker = "cellSet \(fan.name) now size "
            guard let line = log.split(separator: "\n").last(where: { $0.contains(marker) }), let found = line.range(of: marker),
                let cells = Int(line[found.upperBound...].prefix { $0.isNumber }), cells > 0
            else { throw FoamEngine.Failure("the fan \(fan.name) has no cells of air in it: it stands outside the tunnel's air or inside a body") }
            let cube = setup.cell / pow(2, Double(level(of: fan)))
            sources.append(
                FoamFanSource(name: fan.name, curve: fan.curve.points, direction: fan.direction, thickness: Double(cells) * cube * cube * cube / fan.area, density: density))
        }
        return sources
    }

    /// What each fan settled at, read where the solver last wrote it in the case at `directory`: for a run split among processes
    /// under the first process's folder, for a region of a case under the region's name.
    static func fanResults(_ sources: [FoamFanSource], in directory: URL, processes: Int, region: String? = nil) throws -> [String: FanResult] {
        guard !sources.isEmpty else { return [:] }
        var time = try FoamCase.latestTime(in: processes > 1 ? directory.appendingPathComponent("processor0") : directory)
        if let region { time.appendPathComponent(region) }
        var results: [String: FanResult] = [:]
        for source in sources {
            let found = try source.read(under: time)
            results[source.name] = FanResult(flow: found.flow, pressure: found.pressure)
        }
        return results
    }

    static func text(_ v: SIMD3<Double>) -> String { "(\(v.x) \(v.y) \(v.z))" }
}

import CrucibleAssistant
import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import simd

/// Judges a model by what it looks like, not by how it was made: the tight box of the bodies the chat added, their
/// volume and what stands at given points, measured on the GPU the way the chat measures. Lengths are in metres.
///
/// Expectations in a case file:
/// - `{"bounds": {"size": [x, y, z], "min": [x, y, z], "max": [x, y, z], "tol": 0.03}}`: the box of the new bodies; a
///   `null` skips an axis; `tol` is the share of the size an end may be off by, plus a millimetre.
/// - `{"volume": [cubic metres, tol]}`: everything solid in the scene, off by at most `tol` of itself.
/// - `{"solid": [[x, y, z], …]}` and `{"empty": [[x, y, z], …]}`: points inside the material and points in the air, from
///   the middle of the new bodies' box in x and y and from its lowest z, since a request seldom says where the part goes.
/// - `{"cad": {"volume": [cubic metres, tol], "size": [x, y, z], "tol": 0.02, "faces": [least, most], "valid": true}}`: the
///   biggest new CAD part by what FreeCAD says of it, exact and not measured on the GPU. The sizes are judged as a set, since
///   a request seldom says which way the part lies.
@MainActor
struct Caliper {
    let probe: SceneProbe
    let graph: ModelGraph
    let registry: ComponentRegistry
    /// The box around the bodies that were not in the project before the case.
    let box: AABB
    let cad: CADPartBuilder
    /// The CAD parts that were not in the project before the case.
    let newCADParts: [ComponentID]

    /// Whether `expectation` is one the caliper judges.
    static func measures(_ expectation: JSONValue) -> Bool {
        ["bounds", "volume", "solid", "empty", "cad"].contains { expectation[$0] != nil }
    }

    enum Failure: Error, CustomStringConvertible {
        case noGPU
        case unreadable(JSONValue)
        var description: String {
            switch self {
            case .noGPU: "no GPU to measure with"
            case .unreadable(let expectation): "cannot read the expectation \(expectation)"
            }
        }
    }

    init(probe: SceneProbe?, cad: CADPartBuilder, store: ProjectStore, start: ModelGraph) throws {
        guard let probe else { throw Failure.noGPU }
        self.probe = probe
        self.cad = cad
        newCADParts = store.graph.components.values.filter { $0.kind == CADPart.kind && start.components[$0.id] == nil }.map(\.id).sorted()
        graph = store.graph
        registry = store.registry
        let extents = try probe.extents(graph, registry: registry)
        box = ShapeCompiler.roots(in: graph).filter { start.components[$0] == nil }
            .compactMap { extents[$0]?.bounds }.reduce(AABB.empty) { $0.union($1) }
    }

    /// What is wrong with the model by this expectation; nil when the caliper does not judge it.
    func problems(of expectation: JSONValue) async throws -> [String]? {
        if case .object(let wanted)? = expectation["bounds"] { return try bounds(wanted) }
        if case .object(let wanted)? = expectation["cad"] { return try await solid(wanted) }
        if case .array(let args)? = expectation["volume"], args.count == 2, let wanted = args[0].number, let tolerance = args[1].number {
            let found = try probe.volume(in: graph, registry: registry)
            return abs(found - wanted) <= tolerance * wanted ? [] : [String(format: "volume %.1f cm³, wanted %.1f cm³", found * 1e6, wanted * 1e6)]
        }
        for (key, inside) in [("solid", true), ("empty", false)] {
            guard case .array(let list)? = expectation[key] else { continue }
            let origin = SIMD3(box.center.x, box.center.y, box.min.z)
            let relative = try list.map { item -> SIMD3<Double> in
                guard let axes = try Self.axes(item), axes.allSatisfy({ $0 != nil }) else { throw Failure.unreadable(item) }
                return SIMD3(axes[0]!, axes[1]!, axes[2]!)
            }
            let found = try probe.samples(relative.map { SIMD3<Float>(origin + $0) }, in: graph, registry: registry)
            let wrong: [SIMD3<Double>] = zip(relative, found).filter { ($0.1.distance <= 0) != inside }.map { $0.0 }
            let where_ = inside ? "in the air" : "in the material"
            let shown = wrong.prefix(4).map { String(format: "(%.1f %.1f %.1f)", $0.x * 1e3, $0.y * 1e3, $0.z * 1e3) }.joined(separator: " ")
            return wrong.isEmpty ? [] : ["\(wrong.count) of \(relative.count) points are \(where_) (mm): \(shown)"]
        }
        return nil
    }

    /// The biggest new CAD part against what the case wants of it.
    private func solid(_ wanted: [String: JSONValue]) async throws -> [String] {
        var solids: [CADResult] = []
        for id in newCADParts { solids.append(try await cad.build(id, in: graph, registry: registry)) }
        guard let solid = solids.max(by: { $0.volume < $1.volume }) else { return ["no CAD part was made"] }
        var wrong: [String] = []
        if case .array(let args)? = wanted["volume"], args.count == 2, let target = args[0].number, let tolerance = args[1].number,
            abs(solid.volume - target) > tolerance * target
        {
            wrong.append(String(format: "volume %.2f cm³, wanted %.2f cm³", solid.volume * 1e6, target * 1e6))
        }
        if let sizes = wanted["size"], let axes = try Self.axes(sizes) {
            let tolerance = wanted["tol"]?.number ?? 0.02
            let wantedSizes = axes.compactMap { $0 }.sorted()
            let found = [solid.bounds.size.x, solid.bounds.size.y, solid.bounds.size.z].sorted()
            // A `null` axis is not judged, so only as many of the sorted sizes are compared as are given.
            if wantedSizes.count == 3, zip(wantedSizes, found).contains(where: { abs($0 - $1) > tolerance * $0 + 1e-4 }) {
                wrong.append("size " + found.map { String(format: "%.1f", $0 * 1e3) }.joined(separator: " × ") + " mm, wanted " + wantedSizes.map { String(format: "%.1f", $0 * 1e3) }.joined(separator: " × ") + " mm (any order)")
            }
        }
        if case .array(let range)? = wanted["faces"], range.count == 2, let least = range[0].number, let most = range[1].number,
            Double(solid.faces) < least || Double(solid.faces) > most
        {
            wrong.append("\(solid.faces) faces, wanted \(Int(least)) to \(Int(most))")
        }
        if wanted["valid"] == true, !solid.valid { wrong.append("the solid is not valid") }
        return wrong
    }

    private func bounds(_ wanted: [String: JSONValue]) throws -> [String] {
        guard !box.isEmpty else { return ["no body was made"] }
        let tolerance = wanted["tol"]?.number ?? 0.03
        let names = ["x", "y", "z"]
        var wrong: [String] = []
        for (key, measure) in [("size", box.size), ("min", box.min), ("max", box.max)] {
            guard let value = wanted[key], let axes = try Self.axes(value) else { continue }
            for axis in 0..<3 {
                guard let target = axes[axis] else { continue }
                // Sizes may be off by a share of themselves; ends by a share of the size along that axis.
                let slack = tolerance * (key == "size" ? target : box.size[axis]) + 1e-3
                if abs(measure[axis] - target) > slack {
                    wrong.append(String(format: "%@ %@ is %.1f mm, wanted %.1f mm", key, names[axis], measure[axis] * 1e3, target * 1e3))
                }
            }
        }
        return wrong
    }

    /// Three numbers, a `null` standing for an axis that is not judged.
    private static func axes(_ value: JSONValue) throws -> [Double?]? {
        guard case .array(let items) = value, items.count == 3 else { throw Failure.unreadable(value) }
        return items.map { $0.number }
    }
}

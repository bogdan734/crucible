import CrucibleCore
import Foundation
import simd

/// Turns the shape nodes of a model into one Metal program. Each node becomes a function of the point in its parent's
/// frame; numbers go into the parameter buffer at offsets fixed by the tree, so only a change of structure (a node,
/// a kind, a mode, a mirror axis) changes the source.
public enum ShapeCompiler {
    /// Floats in a node's block before its own numbers; see `ShapeMSL`.
    static let header = 18

    /// `turn` rad sees the scene from a frame turned about the vertical through the origin: what the program has at a point is
    /// what the model has at that point turned by `turn`, so a wind that blows across the model at that angle to its x blows along
    /// the program's x.
    public static func compile(
        _ graph: ModelGraph, bodies: [ComponentID], registry: ComponentRegistry, turn: Double = 0
    ) throws(ShapeError) -> ShapeProgram {
        var builder = Builder(graph: graph, registry: registry)
        let seen = ShapeFrame(rotation: ShapeFrame.rotation(rx: 0, ry: 0, rz: -turn), translation: .zero, scale: 1)
        let turned = turn == 0 ? "" : "    p = float3(\(Float(cos(turn)))f * p.x - \(Float(sin(turn)))f * p.y, \(Float(sin(turn)))f * p.x + \(Float(cos(turn)))f * p.y, p.z);\n"
        var shapeBodies: [ShapeBody] = []
        var calls = ""
        for (index, id) in bodies.enumerated() {
            guard let component = graph.components[id] else { throw .unknownComponent(id) }
            guard ShapeKinds.isShape(component.kind) else { throw .notAShape(id) }
            guard registry.spec(component.kind) != nil else { throw .unknownKind(component.kind) }
            let node = builder.emit(id, ancestors: [])
            shapeBodies.append(ShapeBody(id: id, kind: component.kind, bounds: seen.apply(to: node.bounds)))
            calls += "    { const float d = n\(node.index)(p, P); if (d < r.x) r = float2(d, \(index).0f); }\n"
        }
        let scene = "float2 scene(float3 p, const device float* P) {\n\(turned)    float2 r = float2(1e9f, -1.0f);\n\(calls)    return r;\n}\n\n"
        let nodeBounds = builder.nodes.indices.map { index in
            seen.apply(to: ShapeFrame.parent(of: builder.nodes[index], in: graph, registry: registry).apply(to: builder.bounds[index]))
        }
        return ShapeProgram(
            source: ShapeMSL.library + Generators.source + builder.code + scene + builder.nodeDistance(turned: turned), parameters: builder.parameters,
            bodies: shapeBodies, nodes: builder.nodes, nodeBounds: nodeBounds, leaves: builder.leaves, missingMeshes: builder.missing)
    }

    /// Shape nodes that are not inside another shape: each one is a body of the scene. Sorted by id.
    public static func roots(in graph: ModelGraph) -> [ComponentID] {
        graph.components.values.filter { component in
            guard ShapeKinds.isShape(component.kind) else { return false }
            guard let parent = component.parent, let parentKind = graph.components[parent]?.kind else { return true }
            return !ShapeKinds.isShape(parentKind)
        }.map(\.id).sorted()
    }

    /// Shape nodes right under `parent` (nil: at the top of the model), sorted by id.
    public static func shapes(under parent: ComponentID?, in graph: ModelGraph) -> [ComponentID] {
        graph.components.values.filter { $0.parent == parent && ShapeKinds.isShape($0.kind) }.map(\.id).sorted()
    }

    /// Points of a loft outline after resampling, so both outlines pair up point by point.
    static let loftPoints = 128
}

private struct Builder {
    let graph: ModelGraph
    let registry: ComponentRegistry
    var parameters: [Float] = []
    var nodes: [ComponentID] = []
    /// Each node's box in its parent's frame, by node index.
    var bounds: [AABB] = []
    var leaves: [Int] = []
    var missing: [ComponentID] = []
    var code = ""
    /// Ancestor indices of each node, root first, and the offset of each node's block.
    private var chains: [[Int]] = []
    private var bases: [Int] = []

    init(graph: ModelGraph, registry: ComponentRegistry) {
        self.graph = graph
        self.registry = registry
    }

    struct Emitted {
        let index: Int
        let base: Int
        /// In the parent's frame.
        let bounds: AABB
    }

    mutating func emit(_ id: ComponentID, ancestors: [Int]) -> Emitted {
        let component = graph.components[id]!
        let index = nodes.count
        nodes.append(id)
        bounds.append(.empty)
        chains.append(ancestors)
        let base = parameters.count
        bases.append(base)
        let transform = ShapeFrame.local(of: id, in: graph, registry: registry)
        var own = ownShape(component)
        if component.kind == "mesh" || component.kind == "cad_part" { own = meshShape(id) }
        parameters += Self.block(transform) + [
            number(id, "blend"), number(id, "shell"), number(id, "round"), number(id, "arraySpacing"), Float(arrayCount(id)),
        ] + own.numbers

        let children = ShapeCompiler.shapes(under: id, in: graph)
        if children.isEmpty { leaves.append(index) }
        var lines = ""
        var cuts = ""
        var intersects = ""
        var local = own.bounds
        var clip: AABB?
        for child in children {
            let emitted = emit(child, ancestors: ancestors + [index])
            let blend = "P[\(emitted.base + 13)]"
            switch choice(child, "mode") {
            case "cut":
                cuts += "    d = smax(d, -n\(emitted.index)(q, P), \(blend));\n"
            case "intersect":
                intersects += "    d = smax(d, n\(emitted.index)(q, P), \(blend));\n"
                clip = clip.map { $0.intersection(emitted.bounds) } ?? emitted.bounds
            default:
                lines += "    d = smin(d, n\(emitted.index)(q, P), \(blend));\n"
                local = local.union(emitted.bounds.expanded(by: Double(number(child, "blend")) / 4))
            }
        }
        if let clip { local = local.intersection(clip) }

        let mirror: String
        switch choice(id, "mirror") {
        case "x", "y", "z": mirror = "    p.\(choice(id, "mirror")) = abs(p.\(choice(id, "mirror")));\n"
        default: mirror = ""
        }
        code += """
            float3 enter\(index)(float3 p, const device float* P) {
                const device float* T = P + \(base);
            \(mirror)    return repeat_x(to_local(p, T), T);
            }

            float n\(index)(float3 p, const device float* P) {
                const device float* T = P + \(base);
                const float3 q = enter\(index)(p, P);
                float d = \(own.expression);
            \(lines)\(cuts)\(intersects)    return finish(d, T);
            }


            """
        bounds[index] = parentBounds(of: id, local: local, transform: transform)
        return Emitted(index: index, base: base, bounds: bounds[index])
    }

    /// The world distance of any node: walk into each ancestor's frame, then scale back.
    func nodeDistance(turned: String) -> String {
        var cases = ""
        for (index, chain) in chains.enumerated() {
            let enter = chain.map { "q = enter\($0)(q, P); " }.joined()
            let scale = chain.map { " * P[\(bases[$0] + 12)]" }.joined()
            cases += "    case \(index): { float3 q = p; \(enter)return n\(index)(q, P)\(scale); }\n"
        }
        return "float node_distance(uint node, float3 p, const device float* P) {\n\(turned)    switch (node) {\n"
            + cases + "    default: return 1e9f;\n    }\n}\n"
    }

    // MARK: Numbers of a node

    /// Rows of Rᵀ, the translation and the scale, as the shader reads them.
    private static func block(_ frame: ShapeFrame) -> [Float] {
        let r = frame.rotation
        return [r.columns.0, r.columns.1, r.columns.2].flatMap { [Float($0.x), Float($0.y), Float($0.z)] }
            + [Float(frame.translation.x), Float(frame.translation.y), Float(frame.translation.z), Float(frame.scale)]
    }

    private mutating func ownShape(_ component: Component) -> OwnShape {
        let id = component.id
        func box(_ half: SIMD3<Double>) -> AABB { AABB(min: -half, max: half) }
        switch component.kind {
        case "sphere":
            let r = double(id, "radius")
            return OwnShape(expression: "length(q) - T[18]", numbers: [Float(r)], bounds: box(SIMD3(repeating: r)))
        case "box", "ellipsoid":
            let half = SIMD3(double(id, "sizeX"), double(id, "sizeY"), double(id, "sizeZ")) / 2
            let call = component.kind == "box" ? "sd_box" : "sd_ellipsoid"
            return OwnShape(expression: "\(call)(q, float3(T[18], T[19], T[20]))", numbers: half.floats, bounds: box(half))
        case "cylinder", "capsule":
            let r = double(id, "radius")
            let h = double(id, "length") / 2
            let reach = component.kind == "capsule" ? h + r : h
            let call = component.kind == "cylinder" ? "sd_cylinder" : "sd_capsule"
            return OwnShape(expression: "\(call)(q, T[18], T[19])", numbers: [Float(r), Float(h)], bounds: box([r, r, reach]))
        case "cone":
            let (r1, r2, h) = (double(id, "radius1"), double(id, "radius2"), double(id, "length") / 2)
            let r = Swift.max(r1, r2)
            return OwnShape(
                expression: "sd_cone(q, T[18], T[19], T[20])", numbers: [Float(r1), Float(r2), Float(h)], bounds: box([r, r, h]))
        case "torus":
            let (major, minor) = (double(id, "majorRadius"), double(id, "minorRadius"))
            return OwnShape(
                expression: "sd_torus(q, T[18], T[19])", numbers: [Float(major), Float(minor)],
                bounds: box([major + minor, major + minor, minor]))
        case "extrude":
            let outline = sketch(id, "profile")
            let h = double(id, "depth") / 2
            let flat = ShapePacking.flatBounds(outline)
            return OwnShape(
                expression: "sd_extrude(q, T[18], T + 20, int(T[19]))",
                numbers: [Float(h), Float(outline.count)] + ShapePacking.padded(outline),
                bounds: AABB(min: [flat.min.x, flat.min.y, -h], max: [flat.max.x, flat.max.y, h]))
        case "revolve":
            let outline = sketch(id, "profile")
            let flat = ShapePacking.flatBounds(outline)
            let r = Swift.max(abs(flat.min.x), abs(flat.max.x))
            return OwnShape(
                expression: "sd_revolve(q, T[18], T + 20, int(T[19]))",
                numbers: [number(id, "angle"), Float(outline.count)] + ShapePacking.padded(outline),
                bounds: AABB(min: [-r, -r, flat.min.y], max: [r, r, flat.max.y]))
        case "loft":
            let bottom = Profile.resampled(sketch(id, "profile"), count: ShapeCompiler.loftPoints)
            let top = Profile.resampled(sketch(id, "profileTop"), count: ShapeCompiler.loftPoints)
            let height = double(id, "height")
            let flat = ShapePacking.flatBounds(bottom + top)
            return OwnShape(
                expression: "sd_loft(q, T[18], T + 20, T + \(20 + 2 * Profile.capacity), int(T[19]))",
                numbers: [Float(height), Float(ShapeCompiler.loftPoints)] + ShapePacking.padded(bottom) + ShapePacking.padded(top),
                bounds: AABB(min: [flat.min.x, flat.min.y, 0], max: [flat.max.x, flat.max.y, height]))
        default:
            return Generators.own(component.kind, ShapeValues(graph: graph, registry: registry, id: id))
                ?? OwnShape(expression: "1e9f", numbers: [], bounds: .empty)
        }
    }

    /// An imported mesh's volume, or the mesh of a CAD part; empty, and listed as missing, while its mesh is not loaded.
    private mutating func meshShape(_ id: ComponentID) -> OwnShape {
        let v = values(id)
        let source: (name: String, metres: Double)?
        if graph.components[id]?.kind == "cad_part" {
            source = ShapeKinds.cadPartKey(of: id, in: graph, registry: registry).map { ($0, 0.001) }  // FreeCAD writes millimetres
        } else if case .text(let hash) = v.value("asset"), let unit = ShapeKinds.fileUnits.first(where: { $0.id == v.choice("unit") }) {
            source = (hash, unit.metres)
        } else {
            source = nil
        }
        guard let source, let volume = MeshStore.shared.volume(source.name, scale: Float(source.metres), cells: v.integer("cells")) else {
            missing.append(id)
            return OwnShape(expression: "1e9f", numbers: [], bounds: .empty)
        }
        return OwnShape(expression: "sd_volume(q, T + 18)", numbers: volume.packed, bounds: volume.bounds)
    }

    /// The node's box in its parent's frame: grown by rounding and shell, repeated, moved, mirrored.
    private func parentBounds(of id: ComponentID, local: AABB, transform: ShapeFrame) -> AABB {
        var bounds = local.expanded(by: double(id, "round") + double(id, "shell") / 2)
        let copies = arrayCount(id)
        if copies > 1, !bounds.isEmpty { bounds.max.x += Double(copies - 1) * double(id, "arraySpacing") }
        bounds = bounds.mapped(transform.apply)
        let axis = ["x": 0, "y": 1, "z": 2][choice(id, "mirror")]
        if let axis, !bounds.isEmpty {
            var mirrored = bounds
            mirrored.min[axis] = -bounds.max[axis]
            mirrored.max[axis] = -bounds.min[axis]
            bounds = bounds.union(mirrored)
        }
        return bounds
    }

    private func sketch(_ id: ComponentID, _ key: ParamKey) -> [SIMD2<Double>] {
        Profile.prepared(values(id).points(key), smooth: values(id).flag("smooth"))
    }

    // MARK: Reading values

    private func double(_ id: ComponentID, _ key: ParamKey) -> Double { values(id).double(key) }
    private func number(_ id: ComponentID, _ key: ParamKey) -> Float { Float(double(id, key)) }
    private func arrayCount(_ id: ComponentID) -> Int { values(id).integer("arrayCount") }
    private func choice(_ id: ComponentID, _ key: ParamKey) -> String { values(id).choice(key) }
    private func values(_ id: ComponentID) -> ShapeValues { ShapeValues(graph: graph, registry: registry, id: id) }
}

/// What a node contributes on its own, before its children: Metal expression of `q` and `T`, its numbers after the
/// common block, and its box in its own frame.
struct OwnShape {
    let expression: String
    let numbers: [Float]
    let bounds: AABB
}

/// A node's values. Every shape kind lists the keys it reads with defaults, and the graph keeps its formulas
/// evaluable, so a missing value is a bug in the kinds, not in the model.
struct ShapeValues {
    let graph: ModelGraph
    let registry: ComponentRegistry
    let id: ComponentID

    func value(_ key: ParamKey) -> ParamValue {
        guard let value = graph.value(of: id, key: key, registry: registry) else {
            preconditionFailure("\(id.raw) has no value for \(key.raw)")
        }
        return value
    }

    func double(_ key: ParamKey) -> Double {
        guard case .number(let number) = value(key) else { preconditionFailure("\(id.raw).\(key.raw) is not a number") }
        return number
    }

    func integer(_ key: ParamKey) -> Int {
        guard case .integer(let number) = value(key) else { preconditionFailure("\(id.raw).\(key.raw) is not an integer") }
        return number
    }

    func choice(_ key: ParamKey) -> String {
        guard case .choice(let option) = value(key) else { preconditionFailure("\(id.raw).\(key.raw) is not a choice") }
        return option
    }

    func flag(_ key: ParamKey) -> Bool {
        guard case .flag(let on) = value(key) else { preconditionFailure("\(id.raw).\(key.raw) is not a flag") }
        return on
    }

    func points(_ key: ParamKey) -> [SIMD2<Double>] {
        guard case .points(let points) = value(key) else { preconditionFailure("\(id.raw).\(key.raw) is not a sketch") }
        return points
    }
}

/// Outlines as the parameter buffer holds them.
enum ShapePacking {
    static func padded(_ outline: [SIMD2<Double>]) -> [Float] {
        let flat = outline.flatMap { [Float($0.x), Float($0.y)] }
        return flat + Array(repeating: 0, count: 2 * Profile.capacity - flat.count)
    }

    static func flatBounds(_ outline: [SIMD2<Double>]) -> (min: SIMD2<Double>, max: SIMD2<Double>) {
        outline.reduce((SIMD2(repeating: .infinity), SIMD2(repeating: -.infinity))) { (simd_min($0.0, $1), simd_max($0.1, $1)) }
    }
}

extension SIMD3 where Scalar == Double {
    fileprivate var floats: [Float] { [Float(x), Float(y), Float(z)] }
}


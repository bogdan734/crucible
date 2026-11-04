import CrucibleCore
import Foundation
import simd

/// Turns the shape nodes of a model into one Metal program. Each node becomes a function of the point in its parent's
/// frame; numbers go into the parameter buffer at offsets fixed by the tree, so only a change of structure (a node,
/// a kind, a mode, a mirror axis) changes the source.
public enum ShapeCompiler {
    /// Floats in a node's block before its own numbers; see `ShapeMSL`.
    static let header = 18

    public static func compile(
        _ graph: ModelGraph, bodies: [ComponentID], registry: ComponentRegistry
    ) throws(ShapeError) -> ShapeProgram {
        var builder = Builder(graph: graph, registry: registry)
        var shapeBodies: [ShapeBody] = []
        var calls = ""
        for (index, id) in bodies.enumerated() {
            guard let component = graph.components[id] else { throw .unknownComponent(id) }
            guard ShapeKinds.isShape(component.kind) else { throw .notAShape(id) }
            guard registry.spec(component.kind) != nil else { throw .unknownKind(component.kind) }
            let node = builder.emit(id, ancestors: [])
            shapeBodies.append(ShapeBody(id: id, bounds: node.bounds))
            calls += "    { const float d = n\(node.index)(p, P); if (d < r.x) r = float2(d, \(index).0f); }\n"
        }
        let scene = "float2 scene(float3 p, const device float* P) {\n    float2 r = float2(1e9f, -1.0f);\n\(calls)    return r;\n}\n\n"
        return ShapeProgram(
            source: ShapeMSL.library + builder.code + scene + builder.nodeDistance(), parameters: builder.parameters,
            bodies: shapeBodies, nodes: builder.nodes, leaves: builder.leaves)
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
    var leaves: [Int] = []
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
        chains.append(ancestors)
        let base = parameters.count
        bases.append(base)
        let transform = transform(of: id)
        let own = ownShape(component)
        parameters += transform.block + [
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
        return Emitted(index: index, base: base, bounds: parentBounds(of: id, local: local, transform: transform))
    }

    /// The world distance of any node: walk into each ancestor's frame, then scale back.
    func nodeDistance() -> String {
        var cases = ""
        for (index, chain) in chains.enumerated() {
            let enter = chain.map { "q = enter\($0)(q, P); " }.joined()
            let scale = chain.map { " * P[\(bases[$0] + 12)]" }.joined()
            cases += "    case \(index): { float3 q = p; \(enter)return n\(index)(q, P)\(scale); }\n"
        }
        return "float node_distance(uint node, float3 p, const device float* P) {\n    switch (node) {\n"
            + cases + "    default: return 1e9f;\n    }\n}\n"
    }

    // MARK: Numbers of a node

    private struct Transform {
        let rotation: simd_double3x3
        let translation: SIMD3<Double>
        let scale: Double

        /// Rows of Rᵀ, the translation and the scale, as the shader reads them.
        var block: [Float] {
            let r = rotation
            return [r.columns.0, r.columns.1, r.columns.2].flatMap { [Float($0.x), Float($0.y), Float($0.z)] }
                + [Float(translation.x), Float(translation.y), Float(translation.z), Float(scale)]
        }

        func apply(_ p: SIMD3<Double>) -> SIMD3<Double> { rotation * (scale * p) + translation }
    }

    private func transform(of id: ComponentID) -> Transform {
        let (cx, sx) = (cos(double(id, "rx")), sin(double(id, "rx")))
        let (cy, sy) = (cos(double(id, "ry")), sin(double(id, "ry")))
        let (cz, sz) = (cos(double(id, "rz")), sin(double(id, "rz")))
        let rx = simd_double3x3(rows: [[1, 0, 0], [0, cx, -sx], [0, sx, cx]])
        let ry = simd_double3x3(rows: [[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
        let rz = simd_double3x3(rows: [[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])
        return Transform(
            rotation: rz * ry * rx, translation: [double(id, "x"), double(id, "y"), double(id, "z")],
            scale: double(id, "scale"))
    }

    private struct Own {
        let expression: String
        let numbers: [Float]
        let bounds: AABB
    }

    private func ownShape(_ component: Component) -> Own {
        let id = component.id
        func box(_ half: SIMD3<Double>) -> AABB { AABB(min: -half, max: half) }
        switch component.kind {
        case "sphere":
            let r = double(id, "radius")
            return Own(expression: "length(q) - T[18]", numbers: [Float(r)], bounds: box(SIMD3(repeating: r)))
        case "box", "ellipsoid":
            let half = SIMD3(double(id, "sizeX"), double(id, "sizeY"), double(id, "sizeZ")) / 2
            let call = component.kind == "box" ? "sd_box" : "sd_ellipsoid"
            return Own(expression: "\(call)(q, float3(T[18], T[19], T[20]))", numbers: half.floats, bounds: box(half))
        case "cylinder", "capsule":
            let r = double(id, "radius")
            let h = double(id, "length") / 2
            let reach = component.kind == "capsule" ? h + r : h
            let call = component.kind == "cylinder" ? "sd_cylinder" : "sd_capsule"
            return Own(expression: "\(call)(q, T[18], T[19])", numbers: [Float(r), Float(h)], bounds: box([r, r, reach]))
        case "cone":
            let (r1, r2, h) = (double(id, "radius1"), double(id, "radius2"), double(id, "length") / 2)
            let r = Swift.max(r1, r2)
            return Own(
                expression: "sd_cone(q, T[18], T[19], T[20])", numbers: [Float(r1), Float(r2), Float(h)], bounds: box([r, r, h]))
        case "torus":
            let (major, minor) = (double(id, "majorRadius"), double(id, "minorRadius"))
            return Own(
                expression: "sd_torus(q, T[18], T[19])", numbers: [Float(major), Float(minor)],
                bounds: box([major + minor, major + minor, minor]))
        case "extrude":
            let outline = sketch(id, "profile")
            let h = double(id, "depth") / 2
            let flat = Self.flatBounds(outline)
            return Own(
                expression: "sd_extrude(q, T[18], T + 20, int(T[19]))",
                numbers: [Float(h), Float(outline.count)] + Self.padded(outline),
                bounds: AABB(min: [flat.min.x, flat.min.y, -h], max: [flat.max.x, flat.max.y, h]))
        case "revolve":
            let outline = sketch(id, "profile")
            let flat = Self.flatBounds(outline)
            let r = Swift.max(abs(flat.min.x), abs(flat.max.x))
            return Own(
                expression: "sd_revolve(q, T[18], T + 20, int(T[19]))",
                numbers: [number(id, "angle"), Float(outline.count)] + Self.padded(outline),
                bounds: AABB(min: [-r, -r, flat.min.y], max: [r, r, flat.max.y]))
        case "loft":
            let bottom = Profile.resampled(sketch(id, "profile"), count: ShapeCompiler.loftPoints)
            let top = Profile.resampled(sketch(id, "profileTop"), count: ShapeCompiler.loftPoints)
            let height = double(id, "height")
            let flat = Self.flatBounds(bottom + top)
            return Own(
                expression: "sd_loft(q, T[18], T + 20, T + \(20 + 2 * Profile.capacity), int(T[19]))",
                numbers: [Float(height), Float(ShapeCompiler.loftPoints)] + Self.padded(bottom) + Self.padded(top),
                bounds: AABB(min: [flat.min.x, flat.min.y, 0], max: [flat.max.x, flat.max.y, height]))
        default:
            return Own(expression: "1e9f", numbers: [], bounds: .empty)
        }
    }

    /// The node's box in its parent's frame: grown by rounding and shell, repeated, moved, mirrored.
    private func parentBounds(of id: ComponentID, local: AABB, transform: Transform) -> AABB {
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
        guard case .points(let points) = value(id, key), case .flag(let smooth) = value(id, "smooth") else {
            preconditionFailure("\(id.raw).\(key.raw) is not a sketch")
        }
        return Profile.prepared(points, smooth: smooth)
    }

    private static func padded(_ outline: [SIMD2<Double>]) -> [Float] {
        let flat = outline.flatMap { [Float($0.x), Float($0.y)] }
        return flat + Array(repeating: 0, count: 2 * Profile.capacity - flat.count)
    }

    private static func flatBounds(_ outline: [SIMD2<Double>]) -> (min: SIMD2<Double>, max: SIMD2<Double>) {
        outline.reduce((SIMD2(repeating: .infinity), SIMD2(repeating: -.infinity))) { ($0.0.min($1), $0.1.max($1)) }
    }

    // MARK: Reading values

    /// Every shape kind lists these keys with defaults, and the graph keeps its formulas evaluable,
    /// so a missing value is a bug in the kinds, not in the model.
    private func value(_ id: ComponentID, _ key: ParamKey) -> ParamValue {
        guard let value = graph.value(of: id, key: key, registry: registry) else {
            preconditionFailure("\(id.raw) has no value for \(key.raw)")
        }
        return value
    }

    private func double(_ id: ComponentID, _ key: ParamKey) -> Double {
        guard case .number(let number) = value(id, key) else { preconditionFailure("\(id.raw).\(key.raw) is not a number") }
        return number
    }

    private func number(_ id: ComponentID, _ key: ParamKey) -> Float { Float(double(id, key)) }

    private func arrayCount(_ id: ComponentID) -> Int {
        guard case .integer(let count) = value(id, "arrayCount") else { preconditionFailure("arrayCount is not an integer") }
        return count
    }

    private func choice(_ id: ComponentID, _ key: ParamKey) -> String {
        guard case .choice(let option) = value(id, key) else { preconditionFailure("\(id.raw).\(key.raw) is not a choice") }
        return option
    }
}

extension SIMD3 where Scalar == Double {
    fileprivate var floats: [Float] { [Float(x), Float(y), Float(z)] }
}

extension SIMD2 where Scalar == Double {
    fileprivate func min(_ other: SIMD2<Double>) -> SIMD2<Double> { simd_min(self, other) }
    fileprivate func max(_ other: SIMD2<Double>) -> SIMD2<Double> { simd_max(self, other) }
}

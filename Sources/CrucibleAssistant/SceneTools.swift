import CrucibleCore
import CrucibleGeometry
import Foundation

/// Tools that let the model see what it built: where each part really stands in the world, and what is wrong with it.
extension ToolBox {
    static var sceneTools: [Tool] { [sceneTool] }

    /// The frame every position in the tools' answers is in; the system prompt says the same.
    static let worldFrame = "x = along the flow, y = across, z = up; metres; the floor is the plane z = 0"

    private static let sceneTool = Tool(
        spec: ToolSpec(
            name: "scene",
            description: "Measure the model in the world (\(worldFrame)): the true box of every shape (min, max, size) and its "
                + "volume in cubic metres, the floor, the size of one flow-grid cell per fidelity, and the problems found: a cut "
                + "that stands clear of its part, a cut or intersect with no part to act on, a body below the floor, a part with "
                + "nothing left, parts thinner than a cell. Look at it after building or moving anything.",
            parameters: schema([:], required: []))
    ) { box, _, _ in
        guard let probe = box.scene else { throw Failure("measuring is not available here") }
        let (graph, registry) = (box.store.graph, box.store.registry)
        let extents: [ComponentID: PartExtent]
        do {
            extents = try await Task.detached { try probe.extents(graph, registry: registry) }.value
        } catch {
            throw Failure("could not measure the model: \(error)")
        }
        return SceneReport(graph: graph, registry: registry, extents: extents, cell: box.cell).json
    }
}

/// What the `scene` tool answers, from the model as it stood when measuring began.
@MainActor
private struct SceneReport {
    /// A body this far under the floor is a fault; closer than that it is a rounding of the measurement.
    static let floorTolerance = 1e-3
    /// Boxes this close count as touching.
    static let touching = 1e-4
    /// Parts named in one problem; the message counts the rest.
    static let namedAtMost = 12

    struct Problem {
        let code: String
        let parts: [ComponentID]
        let message: String
    }

    let graph: ModelGraph
    let registry: ComponentRegistry
    let extents: [ComponentID: PartExtent]
    let cell: (@MainActor (AABB, Fidelity) -> Double?)?

    var json: JSONValue {
        let order = ShapeCompiler.roots(in: graph).flatMap(subtree).filter { extents[$0] != nil }
        var answer: [String: JSONValue] = [
            "frame": .string(ToolBox.worldFrame), "floor": .string(floor),
            "parts": .array(order.compactMap { extents[$0].map(row) }),
            "problems": .array(problems(in: order).map(row)),
        ]
        if let body = bodyBounds, let cell {
            let edges = Fidelity.allCases.compactMap { fidelity in cell(body, fidelity).map { (fidelity.rawValue, JSONValue.number(Self.metres($0))) } }
            if !edges.isEmpty { answer["cell"] = .object(Dictionary(uniqueKeysWithValues: edges)) }
        }
        return .object(answer)
    }

    // MARK: Rows

    private func row(_ extent: PartExtent) -> JSONValue {
        guard let component = graph.components[extent.id] else { return .null }
        var row: [String: JSONValue] = ["id": .string(extent.id.raw), "kind": .string(component.kind), "name": .string(component.name)]
        if let parent = component.parent { row["parent"] = .string(parent.raw) }
        if mode(of: extent.id) != "add" { row["mode"] = .string(mode(of: extent.id)) }
        if extent.bounds.isEmpty {
            row["empty"] = true
        } else {
            row["min"] = Self.vector(extent.bounds.min)
            row["max"] = Self.vector(extent.bounds.max)
            row["size"] = Self.vector(extent.bounds.size)
            row["volume"] = .number(Self.significant(extent.volume))
        }
        if extent.approximate { row["approximate"] = true }
        return .object(row)
    }

    private func row(_ problem: Problem) -> JSONValue {
        [
            "code": .string(problem.code), "parts": .array(problem.parts.prefix(Self.namedAtMost).map { .string($0.raw) }),
            "message": .string(problem.message),
        ]
    }

    // MARK: The model's own words

    private var road: String? {
        guard let tunnel = ShapePlacement.tunnel(in: graph), case .choice(let road)? = graph.value(of: tunnel, key: "road", registry: registry)
        else { return nil }
        return road
    }

    private var floor: String {
        switch road {
        case "moving": "a moving road at z = 0, the tunnel's floor: no body should go below it"
        case "fixed": "a fixed floor at z = 0, the tunnel's floor: no body should go below it"
        case "none": "no floor: free stream, z = 0 is only the origin"
        default: "no wind tunnel in the project yet; its floor would be the plane z = 0"
        }
    }

    private func mode(of id: ComponentID) -> String {
        guard case .choice(let mode)? = graph.value(of: id, key: "mode", registry: registry) else { return "add" }
        return mode
    }

    private func isInsideAShape(_ id: ComponentID) -> Bool {
        guard let parent = graph.components[id]?.parent, let kind = graph.components[parent]?.kind else { return false }
        return ShapeKinds.isShape(kind)
    }

    private func subtree(_ id: ComponentID) -> [ComponentID] {
        [id] + ShapeCompiler.shapes(under: id, in: graph).flatMap(subtree)
    }

    // MARK: Problems

    /// The box around everything solid that stands at the top of the model.
    private var bodyBounds: AABB? {
        let box = extents.values.filter { !isInsideAShape($0.id) && mode(of: $0.id) == "add" }.reduce(AABB.empty) { $0.union($1.bounds) }
        return box.isEmpty ? nil : box
    }

    private func problems(in order: [ComponentID]) -> [Problem] {
        var found: [Problem] = []
        let empty = order.filter { extents[$0]?.bounds.isEmpty == true }
        if !empty.isEmpty {
            found.append(Problem(
                code: "emptyPart", parts: empty,
                message: "nothing is left of \(Self.list(empty)): cut away completely, of zero size, or a mesh that is not loaded"))
        }
        for id in order {
            guard let extent = extents[id], !extent.bounds.isEmpty else { continue }
            let mode = mode(of: id)
            if mode != "add" && !isInsideAShape(id) {
                found.append(Problem(
                    code: "modeHasNoParent", parts: [id],
                    message: "\(id.raw) is set to \(mode) but is not inside a shape, so it stands as a solid body; move it into the shape it should \(mode == "cut" ? "cut" : "clip")"))
            }
            if mode == "cut", let parent = graph.components[id]?.parent, let up = extents[parent], !up.bounds.isEmpty,
                up.bounds.expanded(by: Self.touching).intersection(extent.bounds).isEmpty
            {
                found.append(Problem(
                    code: "cutMissesParent", parts: [id],
                    message: "\(id.raw) cuts \(parent.raw) but stands clear of it: it spans \(Self.box(extent.bounds)) and the part \(Self.box(up.bounds)); move it into the part"))
            }
            if road != "none", !isInsideAShape(id), mode == "add", extent.bounds.min.z < -Self.floorTolerance {
                found.append(Problem(
                    code: "belowFloor", parts: [id],
                    message: "\(id.raw) goes \(Self.number(-extent.bounds.min.z)) m below the floor (its lowest point is z = \(Self.number(extent.bounds.min.z)) m); raise it or set it on the floor"))
            }
        }
        if let body = bodyBounds, let edge = cell?(body, .look), edge > 0 {
            let thin = order.filter { id in
                guard let extent = extents[id], !extent.bounds.isEmpty, mode(of: id) == "add" else { return false }
                return min(extent.bounds.size.x, extent.bounds.size.y, extent.bounds.size.z) < edge
            }
            if !thin.isEmpty {
                found.append(Problem(
                    code: "thinnerThanCell", parts: thin,
                    message: "\(Self.list(thin)) \(thin.count == 1 ? "is" : "are") thinner than one cell of the look run (\(Self.significant(edge * 1000)) mm): the flow sees it as nothing or as a block; thicken it or run a finer fidelity"))
            }
        }
        return found
    }

    // MARK: Numbers

    /// Metres to ten micrometres, four significant digits: the measurement is no better, and a model reads fewer tokens.
    static func metres(_ value: Double) -> Double { significant((value * 1e5).rounded() / 1e5) }

    static func significant(_ value: Double) -> Double {
        value == 0 ? 0 : Double(String(format: "%.4g", value)) ?? value
    }

    private static func number(_ metres: Double) -> String { String(Self.metres(metres)) }

    private static func vector(_ point: SIMD3<Double>) -> JSONValue {
        .array([.number(metres(point.x)), .number(metres(point.y)), .number(metres(point.z))])
    }

    private static func box(_ box: AABB) -> String {
        func point(_ p: SIMD3<Double>) -> String { "(\(number(p.x)), \(number(p.y)), \(number(p.z)))" }
        return "\(point(box.min)) to \(point(box.max))"
    }

    private static func list(_ ids: [ComponentID]) -> String {
        let named = ids.prefix(namedAtMost).map(\.raw).joined(separator: ", ")
        return ids.count > namedAtMost ? named + " and \(ids.count - namedAtMost) more" : named
    }
}

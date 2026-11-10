import CrucibleCore
import CrucibleGeometry
import Foundation

/// Tools that let the model see what it built: where each part really stands in the world, and what is wrong with it.
extension ToolBox {
    static var sceneTools: [Tool] { [sceneTool, sectionTool] }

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
        guard let report = try await box.measuredScene() else { throw Failure("measuring is not available here") }
        return report.json
    }

    /// The model measured as it stands, off the main actor; nil where there is no probe.
    func measuredScene() async throws -> SceneReport? {
        guard scene != nil else { return nil }
        let graph = store.graph
        return SceneReport(graph: graph, registry: store.registry, extents: try await measured(graph), cell: cell)
    }

    /// The true box and volume of every shape of `graph`, measured off the main actor.
    func measured(_ graph: ModelGraph) async throws -> [ComponentID: PartExtent] {
        guard let probe = scene else { throw Failure("measuring is not available here") }
        let registry = store.registry
        try await buildCADParts(in: graph)
        do {
            return try await Task.detached { try probe.extents(graph, registry: registry) }.value
        } catch {
            throw Failure("could not measure the model: \(error)")
        }
    }

    /// The road of the first tunnel: moving, fixed or none; nil when the project has no tunnel.
    static func road(in graph: ModelGraph, registry: ComponentRegistry) -> String? {
        guard let tunnel = ShapePlacement.tunnel(in: graph), case .choice(let road)? = graph.value(of: tunnel, key: "road", registry: registry)
        else { return nil }
        return road
    }

    private static let sectionTool = Tool(
        spec: ToolSpec(
            name: "section",
            description: "Cut the model with a plane and draw what the cut meets in characters, to see shapes, holes and how "
                + "parts sit on each other. Planes: side (x to the right, z up, cut at a y), top (x to the right, y up the page, "
                + "cut at a z), front (y to the right, z up, cut at an x). A letter is a part (see legend), '.' is air, '=' is the "
                + "floor. Give component to zoom in on one part, however small.",
            parameters: schema(
                ["component": "zoom in on this part and what is added to it"], required: ["plane"],
                extra: [
                    "plane": ["type": "string", "enum": ["side", "top", "front"], "description": "side, top or front"],
                    "at": ["type": "number", "description": "where the plane stands, metres; by default through the middle of the model"],
                    "columns": ["type": "integer", "description": "width of the picture in characters, 20 to 120; 80 by default"],
                ]))
    ) { box, arguments, _ in
        guard let probe = box.scene else { throw Failure("measuring is not available here") }
        guard let plane = arguments["plane"]?.string.flatMap(SectionPlane.init(rawValue:)) else { throw Failure("plane is side, top or front") }
        let only = try arguments["component"]?.string.map { _ in try box.component(arguments).id }
        let (at, columns) = (arguments["at"]?.number, arguments["columns"]?.number.map { Int($0) } ?? 80)
        let (graph, registry) = (box.store.graph, box.store.registry)
        let floor = road(in: graph, registry: registry) != "none"
        let picture: SectionPicture
        do {
            picture = try await Task.detached {
                try probe.section(plane, at: at, columns: columns, only: only, floor: floor, in: graph, registry: registry)
            }.value
        } catch SectionError.nothingToDraw {
            throw Failure("nothing to draw: the model has no solid" + (only.map { " in \($0.raw)" } ?? " yet"))
        } catch {
            throw Failure("could not cut the model: \(error)")
        }
        return SectionReport(picture: picture, plane: plane).json
    }
}

/// What the `section` tool answers.
private struct SectionReport {
    let picture: SectionPicture
    let plane: SectionPlane

    var json: JSONValue {
        let names = plane.axisNames
        func range(_ range: ClosedRange<Double>) -> JSONValue { [.number(Digits.metres(range.lowerBound)), .number(Digits.metres(range.upperBound))] }
        var answer: [String: JSONValue] = [
            "plane": .string(plane.rawValue), "at": .string("\(names.normal) = \(Digits.metres(picture.at)) m"),
            "axes": .string("\(names.across) runs to the right, \(names.up) up the page"),
            "window": .object([names.across: range(picture.horizontal), names.up: range(picture.vertical)]),
            "metresPerColumn": .number(Digits.metres(picture.metresPerColumn)), "metresPerRow": .number(Digits.metres(picture.metresPerRow)),
            "rows": .array(picture.rows.map { .string($0) }),
            "legend": .object(Dictionary(uniqueKeysWithValues: picture.legend.map { (String($0.symbol), .string($0.id.raw)) })),
        ]
        if picture.legend.isEmpty {
            let reach = picture.reach
            answer["note"] = .string(
                "the plane cuts nothing at \(names.normal) = \(Digits.metres(picture.at)) m; the model spans \(names.normal) from "
                    + "\(Digits.metres(reach.lowerBound)) to \(Digits.metres(reach.upperBound)) m")
        }
        return .object(answer)
    }
}

/// Numbers as the model reads them: the measurement is no better than ten micrometres and four significant digits,
/// and a model reads fewer tokens.
enum Digits {
    static func metres(_ value: Double) -> Double { significant((value * 1e5).rounded() / 1e5) }

    static func significant(_ value: Double) -> Double {
        value == 0 ? 0 : Double(String(format: "%.4g", value)) ?? value
    }
}

/// What the `scene` tool answers, from the model as it stood when measuring began.
@MainActor
struct SceneReport {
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

    /// Every shape, parents before their parts.
    private var order: [ComponentID] { ShapeCompiler.roots(in: graph).flatMap(subtree).filter { extents[$0] != nil } }

    /// What is wrong, as the tools tell it.
    var problemList: [JSONValue] { problems(in: order).map(row) }

    /// One shape as the tools tell it: what it is and where it stands; nil for a component that is no shape.
    func partRow(_ id: ComponentID) -> [String: JSONValue]? {
        guard let extent = extents[id], case .object(let row) = row(extent) else { return nil }
        return row
    }

    var json: JSONValue {
        var answer: [String: JSONValue] = [
            "frame": .string(ToolBox.worldFrame), "floor": .string(floor),
            "parts": .array(order.compactMap { extents[$0].map(row) }), "problems": .array(problemList),
        ]
        if let body = bodyBounds, let cell {
            let edges = Fidelity.allCases.compactMap { fidelity in cell(body, fidelity).map { (fidelity.rawValue, JSONValue.number(Digits.metres($0))) } }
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
            row["volume"] = .number(Digits.significant(extent.volume))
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

    private var road: String? { ToolBox.road(in: graph, registry: registry) }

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
                    message: "\(Self.list(thin)) \(thin.count == 1 ? "is" : "are") thinner than one cell of the look run (\(Digits.significant(edge * 1000)) mm): the flow sees it as nothing or as a block; thicken it or run a finer fidelity"))
            }
        }
        return found
    }

    // MARK: Numbers

    private static func number(_ metres: Double) -> String { String(Digits.metres(metres)) }

    private static func vector(_ point: SIMD3<Double>) -> JSONValue {
        .array([.number(Digits.metres(point.x)), .number(Digits.metres(point.y)), .number(Digits.metres(point.z))])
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

import CrucibleCore
import CrucibleGeometry
import Foundation
import simd

/// What a `group` stores in its `assembly`: the part that stays put and the mates between the parts. Mates name a part by
/// its component id. Without a `ground` the first part by id stays.
public struct CADAssemblySpec: Codable, Equatable, Sendable {
    public var ground: String?
    public var mates: [CADMate]

    public init(ground: String? = nil, mates: [CADMate] = []) {
        self.ground = ground
        self.mates = mates
    }
}

public enum CADAssemblyError: Error, Equatable, CustomStringConvertible {
    case notAnAssembly(ComponentID)
    case unreadable(ComponentID, String)
    case unknownGround(String, parts: [ComponentID])
    case scaled(ComponentID)
    case drivenByFormula(part: ComponentID, key: ParamKey, formula: String)

    public var description: String {
        switch self {
        case .notAnAssembly(let id): "\(id.raw) is not a group"
        case .unreadable(let id, let why): "the assembly of \(id.raw) cannot be read: \(why)"
        case let .unknownGround(name, parts):
            "\(name) is not a part of the assembly (the parts are \(parts.map(\.raw).joined(separator: ", ")))"
        case .scaled(let id): "\(id.raw) is scaled, and a mate solves parts at their own size; set its scale back to 1"
        case let .drivenByFormula(part, key, formula):
            "\(key.raw) of \(part.raw) is a formula (\(formula)), and solving moves a part by changing its x, y, z, rx, ry and rz; "
                + "free it first with {\"op\": \"set\", \"part\": \"\(part.raw)\", \"formulas\": {\"\(key.raw)\": \"\"}}"
        }
    }
}

/// One line of the bill of materials: parts with the same steps and numbers are one line.
public struct CADBillLine: Equatable, Sendable {
    public var name: String
    public var count: Int
    public var ids: [ComponentID]
    /// Cubic metres, of one.
    public var volume: Double

    /// The bill as a CSV file; a field with a comma or a quote in it is quoted.
    public static func csv(_ lines: [CADBillLine]) -> String {
        let head = ["name", "count", "volume_cm3", "parts"]
        let rows = lines.map {
            [field($0.name), String($0.count), String(format: "%.3f", $0.volume * 1e6), field($0.ids.map(\.raw).joined(separator: " "))]
        }
        return ([head] + rows).map { $0.joined(separator: ",") }.joined(separator: "\n")
    }

    private static func field(_ text: String) -> String {
        guard text.contains(where: { ",\"\n".contains($0) }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

/// A group of CAD parts and the mates that hold them together, read from the model as it is now. Its poses are in the
/// frame of the group, so the group's own place does not matter to the solver.
public struct CADAssembly: Sendable {
    public struct Part: Equatable, Sendable {
        public var id: ComponentID
        public var name: String
        /// The same steps and numbers give the same key, which is how the bill finds equal parts.
        public var key: String
        public var pose: CADPose
    }

    public let group: ComponentID
    public let spec: CADAssemblySpec
    /// The ground part first, then the others by id.
    public let parts: [Part]
    private let graph: ModelGraph
    private let registry: ComponentRegistry

    /// Below this a move is the solver's rounding: a nanometre, a nanoradian.
    private static let negligible = 1e-9

    public static func read(_ group: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws -> CADAssembly {
        guard let node = graph.components[group], node.kind == ShapeKinds.group.kind else { throw CADAssemblyError.notAnAssembly(group) }
        let spec = try spec(of: node)
        var parts: [Part] = []
        for id in graph.components.values.filter({ $0.parent == group && $0.kind == CADPart.kind }).map(\.id).sorted() {
            parts.append(try part(id, in: graph, registry: registry))
        }
        if let ground = spec.ground {
            guard let at = parts.firstIndex(where: { $0.id.raw == ground }) else {
                throw CADAssemblyError.unknownGround(ground, parts: parts.map(\.id))
            }
            parts.insert(parts.remove(at: at), at: 0)
        }
        return CADAssembly(group: group, spec: spec, parts: parts, graph: graph, registry: registry)
    }

    /// Sorted keys, so the same mates are always the same text.
    public static func text(of spec: CADAssemblySpec) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(spec), as: UTF8.self)
    }

    /// Whether a group stores mates, which is what makes it an assembly and not only a group.
    public static func isAssembly(_ node: Component) -> Bool {
        guard node.kind == ShapeKinds.group.kind, case .text(let text)? = node.values["assembly"] else { return false }
        return !text.isEmpty
    }

    /// The mates a group stores; none while it stores nothing.
    public static func spec(of node: Component) throws -> CADAssemblySpec {
        guard case .text(let text)? = node.values["assembly"], !text.isEmpty else { return CADAssemblySpec() }
        do {
            return try JSONDecoder().decode(CADAssemblySpec.self, from: Data(text.utf8))
        } catch {
            throw CADAssemblyError.unreadable(node.id, "\(error)")
        }
    }

    private static func part(_ id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws -> Part {
        func number(_ key: ParamKey) throws -> Double {
            guard case .number(let value)? = graph.value(of: id, key: key, registry: registry) else { throw CADPartError.parameterDoesNotEvaluate(id) }
            return value
        }
        guard try number("scale") == 1 else { throw CADAssemblyError.scaled(id) }
        guard let key = ShapeKinds.cadPartKey(of: id, in: graph, registry: registry) else { throw CADPartError.parameterDoesNotEvaluate(id) }
        let position = SIMD3(try number("x"), try number("y"), try number("z"))
        let rotation = SIMD3(try number("rx"), try number("ry"), try number("rz"))
        return Part(id: id, name: graph.components[id]?.name ?? id.raw, key: key, pose: CADPose(position: position, rotation: rotation))
    }

    // MARK: Solving

    /// Builds every part, then has FreeCAD's solver place them so that every mate holds. The ground part stays where it is.
    public func solve(builder: CADPartBuilder) async throws -> CADAssemblySolution {
        try await builder.engine.assemble(try await placed(builder), mates: spec.mates)
    }

    /// The parts where they stand now, with the box round each and the pairs that overlap; no mate is solved.
    public func measure(builder: CADPartBuilder) async throws -> CADAssemblySolution {
        try await builder.engine.assemble(try await placed(builder), mates: [])
    }

    private func placed(_ builder: CADPartBuilder) async throws -> [CADAssemblyPart] {
        var placed: [CADAssemblyPart] = []
        for part in parts {
            let built = try await builder.build(part.id, in: graph, registry: registry)
            placed.append(CADAssemblyPart(
                name: part.id.raw, step: built.step, pose: part.pose, fastener: try isFastener(part.id), whole: graph.components[part.id].map(CADPart.isLeftWhole) ?? false))
        }
        return placed
    }

    /// Whether the part is a screw, a nut or a washer. Not kept in `Part`: a field after its poses made the loop over the parts of
    /// `placed` crash in `swift_task_dealloc` (Swift 6.2, debug build of the tests), so it is read from the model where it is used.
    private func isFastener(_ id: ComponentID) throws -> Bool {
        guard let component = graph.components[id] else { throw CADPartError.notACADPart(id) }
        return try CADPart.recipe(of: component).isFastener
    }

    /// The material of each part that has one, by its component id; a part's card that does not read says why.
    public func materials() throws(CADMaterialCard.Problem) -> [String: CADMaterial] {
        var found: [String: CADMaterial] = [:]
        for part in parts {
            guard let component = graph.components[part.id], let material = try CADPart.material(of: component, in: graph, registry: registry) else { continue }
            found[part.id.raw] = material
        }
        return found
    }

    /// The parts, where they stand now, held and pushed as one and bonded where they touch; each is named by its component id.
    public func stress(builder: CADPartBuilder, study: CADAssemblyStudy) async throws -> CADAssemblyStress {
        try await builder.engine.stress(placing: try await placed(builder), study: study)
    }

    /// The parts, where they stand now, pressed together as the study says and left apart where they touch; each is named by its
    /// component id.
    public func contact(builder: CADPartBuilder, study: CADContactStudy) async throws -> CADContactResult {
        try await builder.engine.contact(placing: try await placed(builder), study: study)
    }

    /// How the parts stop a body that strikes them as the contact study sets them (`CADEngine.impact`).
    public func impact(_ strike: CADImpact, builder: CADPartBuilder, study: CADContactStudy) async throws -> CADImpactResult {
        try await builder.engine.impact(strike, placing: try await placed(builder), study: study)
    }

    /// Writes the parts, where they stand, as one STEP file; each is named by its component id.
    public func export(to file: URL, builder: CADPartBuilder) async throws {
        _ = try await builder.engine.assemble(try await placed(builder), mates: [], export: file)
    }

    /// The parts, where they stand now, seen from `sides` as one solid, with the list of them and, in the isometric view, where each
    /// line of it shows. No mate is solved.
    public func drawing(
        builder: CADPartBuilder, sides: [CADDrawing.Side] = CADDrawing.Side.usual, section: CADDrawing.Section? = nil, exploded: Explosion? = nil
    ) async throws -> CADDrawing {
        let standing = try await placed(builder)
        var moves: [SIMD3<Double>]?
        if let exploded {
            // The same pulling apart as the 3D view's, measured on the box round each part where it stands.
            let boxes = try await builder.engine.assemble(standing, mates: []).bounds
            let offsets = Explosion.offsets(boxes: Dictionary(uniqueKeysWithValues: boxes.map { (ComponentID($0.key), $0.value) }), axis: exploded.axis, factor: exploded.factor)
            moves = standing.map { offsets[ComponentID($0.name)] ?? .zero }
        }
        var drawing = try await builder.engine.drawing(placing: standing, sides: sides, section: section, explode: moves)
        let (bill, itemOf) = try await billed(builder)
        drawing.bill = bill
        drawing.views = Self.numbered(drawing.views, by: itemOf)
        return drawing
    }

    /// One line for each shape in each material, in the order the parts come, with the mass of one when its material is known; and
    /// the number of the line, from 1, that each part is on.
    private func billed(_ builder: CADPartBuilder) async throws -> (lines: [CADDrawing.BillLine], itemOf: [Int]) {
        var lines: [CADDrawing.BillLine] = []
        var lineOf: [String: Int] = [:]
        var itemOf: [Int] = []
        for part in parts {
            let material = try graph.components[part.id].flatMap { try CADPart.material(of: $0, in: graph, registry: registry) }
            let kind = part.key + "/" + (material?.name ?? "")
            if let line = lineOf[kind] {
                lines[line].count += 1
                itemOf.append(line + 1)
                continue
            }
            let built = try await builder.build(part.id, in: graph, registry: registry)
            lineOf[kind] = lines.count
            itemOf.append(lines.count + 1)
            lines.append(.init(name: part.name, count: 1, material: material?.name, mass: material.map { built.volume * $0.density }))
        }
        return (lines, itemOf)
    }

    /// The anchors of the views, numbered by the place of the part, as anchors of the lines of the bill, each line once: on the
    /// isometric view if it shows there, else on the first of the others that does. (A part the isometric view hides can show on
    /// the section; so can the twin of a part that it shows.)
    static func numbered(_ views: [CADDrawing.View], by itemOf: [Int]) -> [CADDrawing.View] {
        var views = views
        var taken = Set<Int>()
        for view in views.indices.filter({ views[$0].side == .iso }) + views.indices.filter({ views[$0].side != .iso }) {
            let anchors = numbered(views[view].anchors, by: itemOf).filter { !taken.contains($0.item) }
            taken.formUnion(anchors.map(\.item))
            views[view].anchors = anchors
        }
        return views
    }

    /// The anchors of one view as anchors of the lines of the bill: the points of parts on one line go together, since a balloon
    /// points at one of them.
    private static func numbered(_ anchors: [CADDrawing.Anchor], by itemOf: [Int]) -> [CADDrawing.Anchor] {
        var merged: [CADDrawing.Anchor] = []
        for anchor in anchors {
            let item = itemOf[anchor.item - 1]
            if let at = merged.firstIndex(where: { $0.item == item }) {
                merged[at].points += anchor.points
            } else {
                merged.append(CADDrawing.Anchor(item: item, points: anchor.points))
            }
        }
        return merged.sorted { $0.item < $1.item }
    }

    /// The parts no mate reaches, which stay where they started; the ground part counts as reached.
    public var unmated: [ComponentID] {
        let reached = Set(spec.mates.flatMap { [$0.a.part, $0.b.part] } + parts.prefix(1).map(\.id.raw))
        return parts.map(\.id).filter { !reached.contains($0.raw) }
    }

    /// The command that puts the parts where the solver left them: one `set` for each number that changed, so one undo.
    /// A number a formula drives cannot be set; that is an error that says how to free it.
    public func commands(for solution: CADAssemblySolution) throws -> Command {
        var commands: [Command] = []
        for part in parts {
            guard let solved = solution.poses[part.id.raw] else { continue }
            for (key, value) in Self.changes(from: part.pose, to: solved) {
                if let formula = graph.components[part.id]?.formulas[key] {
                    throw CADAssemblyError.drivenByFormula(part: part.id, key: key, formula: formula.text)
                }
                commands.append(.set(part.id, key, .number(value)))
            }
        }
        return .batch(commands)
    }

    /// The numbers of a part's frame that differ between two poses. A turn that is the same turn written with other angles
    /// (4 radians and 4 − 2π) is no change.
    private static func changes(from now: CADPose, to next: CADPose) -> [(ParamKey, Double)] {
        var changes: [(ParamKey, Double)] = []
        for (index, key) in ["x", "y", "z"].enumerated() where abs(next.position[index] - now.position[index]) > negligible {
            changes.append((ParamKey(key), next.position[index]))
        }
        guard !sameTurn(now.rotation, next.rotation) else { return changes }
        for (index, key) in ["rx", "ry", "rz"].enumerated() where abs(next.rotation[index] - now.rotation[index]) > negligible {
            changes.append((ParamKey(key), next.rotation[index]))
        }
        return changes
    }

    private static func sameTurn(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool {
        let first = ShapeFrame.rotation(rx: a.x, ry: a.y, rz: a.z)
        let second = ShapeFrame.rotation(rx: b.x, ry: b.y, rz: b.z)
        return (0..<3).allSatisfy { simd_length(first[$0] - second[$0]) < negligible }
    }

    // MARK: Reading the result

    /// The bill of materials: one line for each kind of part, in the order the parts come, with the exact volume of one.
    /// Building a part again costs nothing when the engine has built it already.
    public func bom(builder: CADPartBuilder) async throws -> [CADBillLine] {
        var lines: [CADBillLine] = []
        var lineOf: [String: Int] = [:]
        for part in parts {
            if let line = lineOf[part.key] {
                lines[line].count += 1
                lines[line].ids.append(part.id)
                continue
            }
            let built = try await builder.build(part.id, in: graph, registry: registry)
            lineOf[part.key] = lines.count
            lines.append(CADBillLine(name: part.name, count: 1, ids: [part.id], volume: built.volume))
        }
        return lines
    }
}

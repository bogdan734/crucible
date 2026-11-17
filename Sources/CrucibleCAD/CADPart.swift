import CrucibleCore
import CrucibleGeometry
import Foundation

/// What a `cad_part` component stores in its `recipe`: the steps and which one is the result. The numbers the steps
/// name are the component's own parameters, so the inspector, formulas and the chat edit them like any other.
public struct CADPartRecipe: Codable, Equatable, Sendable {
    public var features: [CADFeature]
    public var result: String?

    public init(features: [CADFeature] = [], result: String? = nil) {
        self.features = features
        self.result = result
    }

    /// Whether the part is a screw, a nut or a washer and nothing else: a section that runs along its axis leaves it whole.
    public var isFastener: Bool {
        !features.isEmpty && features.allSatisfy { [.bolt, .nut, .washer].contains($0.kind) }
    }

    /// Whether the part is a key and nothing else: a section that runs along it leaves it whole, as drawings show keys.
    public var isKey: Bool {
        !features.isEmpty && features.allSatisfy { $0.kind == .key }
    }
}

public enum CADPartError: Error, Equatable, CustomStringConvertible {
    case notACADPart(ComponentID)
    case unreadableRecipe(ComponentID, String)
    case noFeatures(ComponentID)
    case parameterDoesNotEvaluate(ComponentID)
    case unknownFeature(String)
    case duplicateFeature(String)
    case featureInUse(String, by: String)
    case positionOutOfRange(Int, count: Int)
    case dangling(String, uses: String)

    public var description: String {
        switch self {
        case .notACADPart(let id): "\(id.raw) is not a CAD part"
        case .unreadableRecipe(let id, let why): "the recipe of \(id.raw) cannot be read: \(why)"
        case .noFeatures(let id): "\(id.raw) has no features yet"
        case .parameterDoesNotEvaluate(let id): "a parameter of \(id.raw) does not evaluate"
        case .unknownFeature(let name): "no feature named \(name)"
        case .duplicateFeature(let name): "a feature named \(name) exists already"
        case .featureInUse(let name, let user): "feature \(name) is used by \(user)"
        case .positionOutOfRange(let position, let count): "position \(position) is outside 0...\(count)"
        case .dangling(let name, let used): "feature \(name) builds on \(used), which no feature before it makes"
        }
    }
}

/// A change of a part's steps.
public enum CADPartEdit: Equatable, Sendable {
    /// At `position` (0 is first), or last when nil.
    case addFeature(CADFeature, at: Int? = nil)
    /// Replaces the step with the same id, in its place.
    case editFeature(CADFeature)
    case removeFeature(String)
    case reorderFeature(String, to: Int)
    /// Steps after the last one; a recipe that names its result is moved to the last of them, so that the part goes on from it.
    case append([CADFeature])
}

extension CADPartRecipe {
    /// The STEP files the recipe reads, by hash, in the order its steps come.
    public var files: [String] { features.compactMap { $0.kind == .import ? $0.file : nil } }

    /// What is wrong with the features before any solid is built: a name used twice, a feature that builds on one that
    /// does not come before it, a result that is none.
    public func problem() -> CADPartError? {
        var known: Set<String> = []
        for feature in features {
            if known.contains(feature.id) { return .duplicateFeature(feature.id) }
            if let missing = [feature.base, feature.tool].compactMap({ $0 }).first(where: { !known.contains($0) }) {
                return .dangling(feature.id, uses: missing)
            }
            known.insert(feature.id)
        }
        if let result, !known.contains(result) { return .unknownFeature(result) }
        return nil
    }
}

public enum CADPart {
    public static let kind = "cad_part"

    public static func recipe(of component: Component) throws(CADPartError) -> CADPartRecipe {
        guard component.kind == kind else { throw .notACADPart(component.id) }
        guard case .text(let text)? = component.values["recipe"], !text.isEmpty else { return CADPartRecipe() }
        do {
            return try JSONDecoder().decode(CADPartRecipe.self, from: Data(text.utf8))
        } catch {
            throw .unreadableRecipe(component.id, "\(error)")
        }
    }

    /// What the part is made of: the material card it names, else the table's material it chose; nil when it has none. A card that
    /// does not read says why.
    public static func material(of component: Component, in graph: ModelGraph, registry: ComponentRegistry) throws(CADMaterialCard.Problem) -> CADMaterial? {
        guard component.kind == kind else { return nil }
        if case .text(let given)? = component.values["materialCard"] {
            let card = given.trimmingCharacters(in: .whitespaces)
            if !card.isEmpty { return try CADMaterialCard.read(ComponentID(card), in: graph, registry: registry).material }
        }
        guard case .choice(let name)? = component.values["material"] else { return nil }
        return CADMaterials.named(name)
    }

    /// Whether the part is left whole where a section runs along its length, as a shaft, a key or a pin is: the owner marked it, or
    /// it is only a key.
    public static func isLeftWhole(_ component: Component) -> Bool {
        guard component.kind == kind else { return false }
        return component.values["section"] == .choice("whole") || ((try? recipe(of: component))?.isKey ?? false)
    }

    /// The recipe FreeCAD builds: the stored steps with the part's current numbers.
    public static func engineRecipe(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws -> CADRecipe {
        guard let component = graph.components[id] else { throw CADPartError.notACADPart(id) }
        let stored = try recipe(of: component)
        guard !stored.features.isEmpty else { throw CADPartError.noFeatures(id) }
        guard let numbers = ShapeKinds.cadNumbers(of: id, in: graph, registry: registry) else {
            throw CADPartError.parameterDoesNotEvaluate(id)
        }
        return CADRecipe(parameters: numbers.mapValues { .number($0) }, features: stored.features, result: stored.result)
    }

    /// A millimetre dimension the steps can name.
    public static func length(_ key: String, mm: Double) -> CustomParameter {
        CustomParameter(key: ParamKey(key), name: key, unit: "mm", value: mm / 1000)
    }

    /// A new part with its numbers; one command, so one undo.
    public static func new(
        _ id: ComponentID, name: String, parent: ComponentID?, parameters: [CustomParameter], recipe: CADPartRecipe,
        values: [ParamKey: ParamValue] = [:]
    ) throws -> Command {
        var all = values
        all["recipe"] = .text(try text(of: recipe))
        let part = Component(id: id, kind: kind, name: name, parent: parent, values: all)
        return .batch([.add(part)] + parameters.map { .addParameter(id, $0) })
    }

    /// The command that changes the part's steps; applying it and undoing it are ordinary model edits.
    public static func command(_ edit: CADPartEdit, on id: ComponentID, in graph: ModelGraph) throws -> Command {
        guard let component = graph.components[id] else { throw CADPartError.notACADPart(id) }
        let changed = try applying(edit, to: try recipe(of: component))
        return .set(id, "recipe", .text(try text(of: changed)))
    }

    static func applying(_ edit: CADPartEdit, to recipe: CADPartRecipe) throws(CADPartError) -> CADPartRecipe {
        var next = recipe
        func index(of name: String) throws(CADPartError) -> Int {
            guard let found = next.features.firstIndex(where: { $0.id == name }) else { throw .unknownFeature(name) }
            return found
        }
        switch edit {
        case let .addFeature(feature, position):
            guard !next.features.contains(where: { $0.id == feature.id }) else { throw .duplicateFeature(feature.id) }
            let at = position ?? next.features.count
            guard (0...next.features.count).contains(at) else { throw .positionOutOfRange(at, count: next.features.count) }
            next.features.insert(feature, at: at)
        case .editFeature(let feature):
            next.features[try index(of: feature.id)] = feature
        case .removeFeature(let name):
            let at = try index(of: name)
            if let user = next.features.first(where: { $0.base == name || $0.tool == name }) { throw .featureInUse(name, by: user.id) }
            if next.result == name { throw .featureInUse(name, by: "the result") }
            next.features.remove(at: at)
        case .append(let features):
            for feature in features {
                guard !next.features.contains(where: { $0.id == feature.id }) else { throw .duplicateFeature(feature.id) }
                next.features.append(feature)
            }
            if next.result != nil, let last = features.last { next.result = last.id }
        case let .reorderFeature(name, position):
            let at = try index(of: name)
            guard (0..<next.features.count).contains(position) else { throw .positionOutOfRange(position, count: next.features.count - 1) }
            next.features.insert(next.features.remove(at: at), at: position)
        }
        if let problem = next.problem() { throw problem }
        return next
    }

    /// Sorted keys, so the same steps are always the same text and the same mesh key.
    public static func text(of recipe: CADPartRecipe) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(recipe), as: UTF8.self)
    }
}

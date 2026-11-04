import CrucibleCore
import CrucibleGeometry

/// What the viewport draws, read from the model.
public struct ViewportScene: Equatable, Sendable {
    public enum Shape: String, Sendable {
        case sphere, cylinder, box
    }

    public struct Body: Equatable, Sendable {
        public let id: ComponentID
        public let shape: Shape
        public let center: SIMD3<Float>
        public let size: SIMD3<Float>
        public let isSelected: Bool
    }

    public let bodies: [Body]
    /// Every shape body of the model, compiled for ray marching.
    public let shapes: ShapeProgram?
    public let selection: ComponentID?

    public init(bodies: [Body] = [], shapes: ShapeProgram? = nil, selection: ComponentID? = nil) {
        self.bodies = bodies
        self.shapes = shapes
        self.selection = selection
    }

    public init(graph: ModelGraph, registry: ComponentRegistry, selection: ComponentID?) {
        func number(_ id: ComponentID, _ key: ParamKey) -> Float? {
            guard case .number(let value) = graph.value(of: id, key: key, registry: registry) else { return nil }
            return Float(value)
        }
        bodies = graph.components.values.sorted { $0.id < $1.id }.compactMap { component in
            guard component.kind == "primitive",
                case .choice(let name) = graph.value(of: component.id, key: "shape", registry: registry),
                let shape = Shape(rawValue: name),
                let sx = number(component.id, "sizeX"), let sy = number(component.id, "sizeY"),
                let sz = number(component.id, "sizeZ"), let x = number(component.id, "x"),
                let y = number(component.id, "y"), let z = number(component.id, "z")
            else { return nil }
            return Body(id: component.id, shape: shape, center: [x, y, z], size: [sx, sy, sz], isSelected: component.id == selection)
        }
        do {
            shapes = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        } catch {
            preconditionFailure("shapes of a valid model failed to compile: \(error)")
        }
        self.selection = selection
    }
}

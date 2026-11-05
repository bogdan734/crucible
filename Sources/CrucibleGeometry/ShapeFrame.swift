import CrucibleCore
import Foundation
import simd

/// A move, a turn and a uniform scale: `p ↦ rotation · (scale · p) + translation`.
public struct ShapeFrame: Sendable, Equatable {
    public var rotation: simd_double3x3
    public var translation: SIMD3<Double>
    public var scale: Double

    public static let identity = ShapeFrame(rotation: matrix_identity_double3x3, translation: .zero, scale: 1)

    public init(rotation: simd_double3x3, translation: SIMD3<Double>, scale: Double) {
        self.rotation = rotation
        self.translation = translation
        self.scale = scale
    }

    public func apply(_ p: SIMD3<Double>) -> SIMD3<Double> { rotation * (scale * p) + translation }

    /// The box around `box` after this frame maps it.
    public func apply(to box: AABB) -> AABB { box.mapped { apply($0) } }

    /// This frame after `inner`: first `inner`, then this one.
    public func composed(with inner: ShapeFrame) -> ShapeFrame {
        ShapeFrame(rotation: rotation * inner.rotation, translation: apply(inner.translation), scale: scale * inner.scale)
    }

    /// The node's own move, turn (x, then y, then z) and scale, from its parameters.
    public static func local(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> ShapeFrame {
        func value(_ key: ParamKey) -> Double {
            guard case .number(let number) = graph.value(of: id, key: key, registry: registry) else {
                preconditionFailure("\(id.raw) has no number \(key.raw)")
            }
            return number
        }
        let (cx, sx) = (cos(value("rx")), sin(value("rx")))
        let (cy, sy) = (cos(value("ry")), sin(value("ry")))
        let (cz, sz) = (cos(value("rz")), sin(value("rz")))
        let rx = simd_double3x3(rows: [[1, 0, 0], [0, cx, -sx], [0, sx, cx]])
        let ry = simd_double3x3(rows: [[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]])
        let rz = simd_double3x3(rows: [[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]])
        return ShapeFrame(rotation: rz * ry * rx, translation: [value("x"), value("y"), value("z")], scale: value("scale"))
    }

    /// The frame a node's x, y and z are measured in: every shape ancestor's own frame, outermost first.
    /// Mirrors and arrays of the ancestors are left out: they copy the node, they do not move it.
    public static func parent(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) -> ShapeFrame {
        var chain: [ComponentID] = []
        var current = graph.components[id]?.parent
        while let ancestor = current, let component = graph.components[ancestor], ShapeKinds.isShape(component.kind) {
            chain.append(ancestor)
            current = component.parent
        }
        return chain.reversed().reduce(ShapeFrame.identity) { $0.composed(with: local(of: $1, in: graph, registry: registry)) }
    }
}

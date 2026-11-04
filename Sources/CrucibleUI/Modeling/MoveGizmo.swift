import CrucibleCore
import CrucibleGeometry
import simd

/// Arrows along the axes a node's x, y and z are measured in. Dragging an arrow moves the node along it; the whole
/// gesture becomes one command, so one undo takes it back.
struct MoveGizmo: Equatable, Sendable {
    let node: ComponentID
    /// Where the arrows start: the node's origin, world metres.
    let origin: SIMD3<Float>
    /// World directions of the parent's x, y and z.
    let axes: [SIMD3<Float>]
    /// Parent units per world metre.
    let unitsPerMetre: Double
    /// The node's x, y and z when the gesture starts.
    let start: SIMD3<Double>

    static let colors: [SIMD4<Float>] = [[0.95, 0.36, 0.36, 1], [0.45, 0.85, 0.45, 1], [0.40, 0.62, 1.0, 1]]

    init?(node: ComponentID, graph: ModelGraph, registry: ComponentRegistry) {
        guard let component = graph.components[node], ShapeKinds.isShape(component.kind) else { return nil }
        let parent = ShapeFrame.parent(of: node, in: graph, registry: registry)
        let local = ShapeFrame.local(of: node, in: graph, registry: registry)
        self.node = node
        origin = SIMD3<Float>(parent.apply(local.translation))
        axes = [parent.rotation.columns.0, parent.rotation.columns.1, parent.rotation.columns.2].map { SIMD3<Float>(simd_normalize($0)) }
        unitsPerMetre = 1 / parent.scale
        start = local.translation
    }

    /// Arrow length in metres: a fixed share of the view, so the arrows keep their size on screen.
    static func length(_ camera: OrbitCamera) -> Float { 0.22 * camera.distance * tan(camera.fieldOfView / 2) }

    /// Start and tip of each arrow in normalized device coordinates, x stretched by the aspect so lengths compare.
    func screenArrows(_ camera: OrbitCamera, aspect: Float) -> [(start: SIMD2<Float>, tip: SIMD2<Float>)]? {
        let viewProjection = camera.projection(aspect: aspect) * camera.viewMatrix()
        func project(_ p: SIMD3<Float>) -> SIMD2<Float>? {
            let clip = viewProjection * SIMD4(p, 1)
            guard clip.w > 1e-4 else { return nil }
            return SIMD2(clip.x / clip.w * aspect, clip.y / clip.w)
        }
        guard let base = project(origin) else { return nil }
        var arrows: [(SIMD2<Float>, SIMD2<Float>)] = []
        for axis in axes {
            guard let tip = project(origin + axis * Self.length(camera)) else { return nil }
            arrows.append((base, tip))
        }
        return arrows
    }

    /// The arrow under a point (normalized device coordinates), nearest first, within `tolerance` of its line.
    func handle(at ndc: SIMD2<Float>, camera: OrbitCamera, aspect: Float, tolerance: Float = 0.04) -> Int? {
        guard let arrows = screenArrows(camera, aspect: aspect) else { return nil }
        let point = SIMD2(ndc.x * aspect, ndc.y)
        var best: (axis: Int, distance: Float)?
        for (axis, arrow) in arrows.enumerated() {
            let along = arrow.tip - arrow.start
            let squared = simd_length_squared(along)
            guard squared > 1e-8 else { continue }
            let t = simd_clamp(simd_dot(point - arrow.start, along) / squared, 0.15, 1.1)
            let distance = simd_distance(point, arrow.start + t * along)
            if distance < tolerance, distance < best?.distance ?? .infinity { best = (axis, distance) }
        }
        return best?.axis
    }

    /// Moves the node along `axis` by the pointer's travel along that arrow on screen.
    func command(axis: Int, from: SIMD2<Float>, to: SIMD2<Float>, camera: OrbitCamera, aspect: Float) -> Command? {
        guard let arrows = screenArrows(camera, aspect: aspect) else { return nil }
        let along = arrows[axis].tip - arrows[axis].start
        let squared = simd_length_squared(along)
        guard squared > 1e-8 else { return nil }
        let travel = SIMD2((to.x - from.x) * aspect, to.y - from.y)
        let metres = Double(simd_dot(travel, along) / squared * Self.length(camera))
        let key: ParamKey = ["x", "y", "z"][axis]
        return .set(node, key, .number(start[axis] + metres * unitsPerMetre))
    }
}

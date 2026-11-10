import simd

/// The ruler as triangles in clip space, drawn over everything: the three legs of the box its points span in the colours of the
/// axes, the line between the points, and a square on each point.
enum RulerOverlay {
    static let line: SIMD4<Float> = [1, 0.72, 0.28, 1]

    static func vertices(_ ruler: Ruler, camera: OrbitCamera, aspect: Float, height: Float) -> [ViewportRenderer.OverlayVertex] {
        guard let first = ruler.points.first else { return [] }
        let viewProjection = camera.projection(aspect: aspect) * camera.viewMatrix()
        let pixel = 2 / Swift.max(height, 1)
        // Clip space with x stretched by the aspect, so that a width is the same across and along; nil behind the camera.
        func project(_ point: SIMD3<Float>) -> SIMD2<Float>? {
            let clip = viewProjection * SIMD4(point, 1)
            return clip.w > 1e-4 ? SIMD2(clip.x / clip.w * aspect, clip.y / clip.w) : nil
        }
        var vertices: [ViewportRenderer.OverlayVertex] = []
        func add(_ points: [SIMD2<Float>], _ color: SIMD4<Float>) {
            vertices += points.map { ViewportRenderer.OverlayVertex(position: [$0.x / aspect, $0.y, 0, 1], color: color) }
        }
        func band(_ a: SIMD3<Float>, _ b: SIMD3<Float>, pixels: Float, _ color: SIMD4<Float>) {
            guard let from = project(a), let to = project(b), simd_distance(from, to) > 1e-6 else { return }
            let direction = simd_normalize(to - from)
            let side = SIMD2(-direction.y, direction.x) * (pixels * pixel / 2)
            add([from - side, from + side, to + side, from - side, to + side, to - side], color)
        }
        func square(_ point: SIMD3<Float>, pixels: Float, _ color: SIMD4<Float>) {
            guard let at = project(point) else { return }
            let half = pixels * pixel / 2
            add([at + [-half, -half], at + [half, -half], at + [half, half], at + [-half, -half], at + [half, half], at + [-half, half]], color)
        }

        var marked = [first]
        if let second = ruler.points.last, ruler.points.count == 2 {
            // The legs run along x, then y, then z from the first point to the second.
            let corners = [first, SIMD3(second.x, first.y, first.z), SIMD3(second.x, second.y, first.z), second]
            for axis in 0..<3 {
                var color = MoveGizmo.colors[axis]
                color.w = 0.85
                band(corners[axis], corners[axis + 1], pixels: 1.5, color)
            }
            band(first, second, pixels: 3, line)
            marked.append(second)
        }
        for point in marked {
            square(point, pixels: 11, [0, 0, 0, 0.8])
            square(point, pixels: 7, line)
        }
        return vertices
    }
}

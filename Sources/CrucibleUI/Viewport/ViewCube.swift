import SwiftUI
import simd

/// The cube in the corner of a CAD program's view: it turns with the eye, and a click on a face, an edge or a corner turns the eye to look
/// from there.
enum ViewCubeGeometry {
    /// A face as the eye sees it, in the plane of the screen with y up, the cube 1 on a side about the origin.
    struct Face {
        let view: ViewportNavigator.StandardView
        /// The corner the label starts at, and the face's edges to its right and up.
        let origin: SIMD2<Float>, right: SIMD2<Float>, up: SIMD2<Float>
        /// The cosine of the angle between the face's normal and the way to the eye.
        let facing: Float

        var corners: [SIMD2<Float>] { [origin, origin + right, origin + right + up, origin + up] }
    }

    /// What a click means: a face, or the direction of an edge or a corner.
    enum Target: Equatable {
        case face(ViewportNavigator.StandardView)
        case direction(SIMD3<Float>)
    }

    /// The faces the eye sees.
    static func faces(for camera: OrbitCamera) -> [Face] {
        sides(for: camera).filter { $0.facing > 0.02 }
    }

    /// Every face, the far ones too, which are turned away from the eye: their `facing` is negative.
    static func sides(for camera: OrbitCamera) -> [Face] {
        let (right, up, toEye) = basis(camera)
        func screen(_ point: SIMD3<Float>) -> SIMD2<Float> { [simd_dot(point, right), simd_dot(point, up)] }
        return axes.map { view, across, upward in
            let normal = view.normal!
            let origin = normal / 2 - across / 2 - upward / 2
            return Face(view: view, origin: screen(origin), right: screen(across), up: screen(upward), facing: simd_dot(normal, toEye))
        }
    }

    /// What lies under `point` of the screen's plane (y up): a corner when near one, else an edge when near one, else the face it is in.
    static func target(at point: SIMD2<Float>, for camera: OrbitCamera) -> Target? {
        let (right, up, toEye) = basis(camera)
        let seen = faces(for: camera).map(\.view.normal!)
        func screen(_ p: SIMD3<Float>) -> SIMD2<Float> { [simd_dot(p, right), simd_dot(p, up)] }
        // The corners and the middles of the edges the eye sees: those that belong to a face it sees and point its way.
        var corners: [SIMD3<Float>] = [], edges: [SIMD3<Float>] = []
        for x in -1...1 {
            for y in -1...1 {
                for z in -1...1 {
                    let d = SIMD3<Float>(Float(x), Float(y), Float(z))
                    let faces = seen.filter { simd_dot($0, d) > 0.5 }
                    let axes = abs(x) + abs(y) + abs(z)
                    guard !faces.isEmpty, simd_dot(d, toEye) > 0 else { continue }
                    if axes == 3 { corners.append(d) } else if axes == 2 { edges.append(d) }
                }
            }
        }
        for (candidates, reach) in [(corners, Float(0.14)), (edges, Float(0.1))] {
            if let near = candidates.min(by: { simd_length(screen($0 / 2) - point) < simd_length(screen($1 / 2) - point) }),
                simd_length(screen(near / 2) - point) < reach
            {
                return .direction(near)
            }
        }
        return faces(for: camera).first { inside(point, $0.corners) }.map { .face($0.view) }
    }

    /// The screen's right and up, and the way from the target to the eye.
    private static func basis(_ camera: OrbitCamera) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let forward = simd_normalize(camera.target - camera.position)
        let right = simd_normalize(simd_cross(forward, [0, 0, 1]))
        return (right, simd_cross(right, forward), -forward)
    }

    private static func inside(_ point: SIMD2<Float>, _ corners: [SIMD2<Float>]) -> Bool {
        let turns = (0..<corners.count).map { index in
            let (a, b) = (corners[index], corners[(index + 1) % corners.count])
            return (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
        }
        return turns.allSatisfy { $0 >= 0 } || turns.allSatisfy { $0 <= 0 }
    }

    /// Each face with the edges its label reads along, to the right and up, as seen straight on.
    private static let axes: [(ViewportNavigator.StandardView, SIMD3<Float>, SIMD3<Float>)] = [
        (.front, [1, 0, 0], [0, 0, 1]), (.back, [-1, 0, 0], [0, 0, 1]), (.right, [0, 1, 0], [0, 0, 1]), (.left, [0, -1, 0], [0, 0, 1]),
        (.top, [1, 0, 0], [0, 1, 0]), (.bottom, [1, 0, 0], [0, -1, 0]),
    ]
}

/// The view cube drawn and clicked.
struct ViewCubeView: View {
    let navigator: ViewportNavigator
    @State private var hovered: ViewCubeGeometry.Target?
    @Environment(\.colorScheme) private var colorScheme

    static let side: CGFloat = 96
    /// Screen points to the cube's unit: the cube's longest diagonal, 1.73, fits with a margin.
    private static let scale = side / 1.9

    var body: some View {
        let camera = navigator.camera
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            func place(_ p: SIMD2<Float>) -> CGPoint { CGPoint(x: centre.x + CGFloat(p.x) * Self.scale, y: centre.y - CGFloat(p.y) * Self.scale) }
            for face in ViewCubeGeometry.faces(for: camera) {
                var path = Path()
                path.addLines(face.corners.map(place))
                path.closeSubpath()
                let lit = colorScheme == .dark ? 0.22 + 0.2 * Double(face.facing) : 0.82 + 0.16 * Double(face.facing)
                let fill = hovered == .face(face.view) ? Color.accentColor.opacity(0.75) : Color(white: lit)
                context.fill(path, with: .color(fill))
                context.stroke(path, with: .color(Color(white: colorScheme == .dark ? 0.6 : 0.45)), lineWidth: 1)
                // The label lies on the face: the face's own right and up carried to the screen, 100 units to its side.
                var label = context
                label.concatenate(Self.transform(face, centre: centre))
                label.draw(
                    Text(face.view.title.uppercased()).font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(hovered == .face(face.view) ? .white : (colorScheme == .dark ? .white : Color(white: 0.2))),
                    at: CGPoint(x: 50, y: 50), anchor: .center)
            }
            if case .direction(let direction)? = hovered {
                let spot = place([simd_dot(direction / 2, camera.screenRight), simd_dot(direction / 2, camera.screenUp)])
                context.fill(Path(ellipseIn: CGRect(x: spot.x - 5, y: spot.y - 5, width: 10, height: 10)), with: .color(.accentColor))
            }
        }
        .frame(width: Self.side, height: Self.side)
        .contentShape(.rect)
        .onContinuousHover { phase in
            if case .active(let location) = phase { hovered = target(at: location) } else { hovered = nil }
        }
        .gesture(SpatialTapGesture().onEnded { value in turn(to: target(at: value.location)) })
        .help("Куб видов: щелчок по грани, ребру или углу поворачивает вид")
    }

    private func target(at location: CGPoint) -> ViewCubeGeometry.Target? {
        let point = SIMD2<Float>(Float((location.x - Self.side / 2) / Self.scale), Float((Self.side / 2 - location.y) / Self.scale))
        return ViewCubeGeometry.target(at: point, for: navigator.camera)
    }

    private func turn(to target: ViewCubeGeometry.Target?) {
        switch target {
        case .face(let view): navigator.show(view)
        case .direction(let direction): navigator.look(from: direction)
        case nil: break
        }
    }

    /// The face's own square, 100 units to a side with its label upright, carried to the screen.
    private static func transform(_ face: ViewCubeGeometry.Face, centre: CGPoint) -> CGAffineTransform {
        let unit = Self.scale / 100
        let (o, u, v) = (face.origin, face.right, face.up)
        return CGAffineTransform(
            a: unit * CGFloat(u.x), b: -unit * CGFloat(u.y), c: -unit * CGFloat(v.x), d: unit * CGFloat(v.y),
            tx: centre.x + Self.scale * CGFloat(o.x + v.x), ty: centre.y - Self.scale * CGFloat(o.y + v.y))
    }
}

extension OrbitCamera {
    var screenRight: SIMD3<Float> { simd_normalize(simd_cross(simd_normalize(target - position), [0, 0, 1])) }
    var screenUp: SIMD3<Float> { simd_cross(screenRight, simd_normalize(target - position)) }
}

import AppKit
import CrucibleCAD
import SwiftUI
import simd

extension SketchFrame {
    /// The view that shows the whole sketch and the origin with a margin; a sketch smaller than 20 mm is shown as 20 mm.
    static func showing(_ geometry: SketchGeometry, size: CGSize) -> SketchFrame {
        let (low, high) = geometry.bounds
        let span = simd_max(high - low, SIMD2(repeating: 20))
        return SketchFrame(centre: (low + high) / 2, pixelsPerUnit: Swift.min(Double(size.width) / span.x, Double(size.height) / span.y) * 0.8)
    }
}

/// The picture of a sketch in the editor, where a click picks or places the next point. What it shows and does comes from the
/// model; it keeps only the view (centre and scale) and where the pointer is.
struct SketchCanvas: View {
    private static let reach = 8.0  // points: how far from a point a click still finds it

    let editor: SketchEditorModel
    @Binding var frame: SketchFrame
    @Binding var size: CGSize

    @State private var pointer: SIMD2<Double>?
    @State private var zoomFrom: Double?

    var body: some View {
        // The drawing runs after `body` and a canvas is drawn again only for what `body` read, so everything the picture shows is
        // read here and handed to it. The pointer matters only to a tool that has a next click to preview.
        let hovered = editor.tool == .select ? nil : pointer
        let picture = SketchPicture(
            frame: frame, geometry: editor.geometry, troubled: editor.troubledElements, picked: Set(editor.selection),
            constraints: editor.sketch.constraints, tool: editor.tool, anchor: editor.anchor, pointer: hovered,
            joinTarget: hovered.flatMap { editor.joinTarget(at: $0, within: Self.reach / frame.pixelsPerUnit) })
        Canvas { context, size in picture.draw(in: &context, size: size) }
            .contentShape(Rectangle())
            .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
            .gesture(SpatialTapGesture().onEnded { tap in click(at: tap.location) })
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { zoom(by: $0.magnification) }
                    .onEnded { _ in zoomFrom = nil })
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): pointer = frame.point(location, size: size)
                case .ended: pointer = nil
                }
            }
            .onAppear { frame = .showing(editor.geometry, size: size) }
            // Once the solver has answered the first time, show where it put things.
            .onChange(of: editor.solution != nil) { frame = .showing(editor.geometry, size: size) }
    }

    private func click(at location: CGPoint) {
        let point = frame.point(location, size: size)
        let reach = Self.reach / frame.pixelsPerUnit
        let adding = NSEvent.modifierFlags.contains(.shift)
        Task { await editor.click(at: point, within: reach, adding: adding) }
    }

    private func zoom(by magnification: Double) {
        if zoomFrom == nil { zoomFrom = frame.pixelsPerUnit }
        frame.pixelsPerUnit = (zoomFrom ?? frame.pixelsPerUnit) * magnification
    }
}

/// What the canvas shows at one moment, and how it is drawn.
@MainActor struct SketchPicture {
    private static let line = Color(red: 0.55, green: 0.72, blue: 0.98)
    private static let construction = Color.white.opacity(0.4)
    private static let picked = Color(red: 1, green: 0.72, blue: 0.28)
    private static let trouble = Color(red: 1, green: 0.35, blue: 0.35)
    private static let note = Color(red: 0.95, green: 0.9, blue: 0.55)

    let frame: SketchFrame
    let geometry: SketchGeometry
    let troubled: Set<Int>
    let picked: Set<CADSketch.Ref>
    let constraints: [CADSketch.Constraint]
    let tool: SketchEditorModel.Tool
    let anchor: SketchEditorModel.Anchor?
    let pointer: SIMD2<Double>?
    /// The point the next click would join, which gets a ring.
    let joinTarget: SIMD2<Double>?

    func draw(in context: inout GraphicsContext, size: CGSize) {
        drawGrid(in: &context, size: size)
        let pickedElements = Set(picked.filter { $0.point == 0 }.map(\.element))
        for (index, element) in geometry.elements.enumerated() {
            let color =
                troubled.contains(index) ? Self.trouble : pickedElements.contains(index) ? Self.picked : element.construction ? Self.construction : Self.line
            let style = StrokeStyle(lineWidth: pickedElements.contains(index) ? 3 : 2, dash: element.construction ? [5, 4] : [])
            context.stroke(path(ofElement: index, size: size), with: .color(color), style: style)
        }
        let pickedPoints = picked.filter { $0.point != 0 }
        for ref in geometry.elements.indices.flatMap(geometry.points(of:)) {
            guard let at = geometry.position(of: ref) else { continue }
            dot(at, big: pickedPoints.contains(ref), color: pickedPoints.contains(ref) ? Self.picked : .white, in: &context, size: size)
        }
        if pickedPoints.contains(SketchGeometry.origin) { dot(.zero, big: true, color: Self.picked, in: &context, size: size) }
        drawNotes(in: &context, size: size)
        drawPreview(in: &context, size: size)
    }

    private func drawGrid(in context: inout GraphicsContext, size: CGSize) {
        let step = frame.gridStep
        let low = frame.point(CGPoint(x: 0, y: size.height), size: size)
        let high = frame.point(CGPoint(x: size.width, y: 0), size: size)
        var grid = Path()
        var x = (low.x / step).rounded(.down) * step
        while x <= high.x {
            grid.move(to: frame.location([x, low.y], size: size))
            grid.addLine(to: frame.location([x, high.y], size: size))
            x += step
        }
        var y = (low.y / step).rounded(.down) * step
        while y <= high.y {
            grid.move(to: frame.location([low.x, y], size: size))
            grid.addLine(to: frame.location([high.x, y], size: size))
            y += step
        }
        context.stroke(grid, with: .color(.white.opacity(0.06)), lineWidth: 1)
        var axes = Path()
        axes.move(to: frame.location([0, low.y], size: size))
        axes.addLine(to: frame.location([0, high.y], size: size))
        axes.move(to: frame.location([low.x, 0], size: size))
        axes.addLine(to: frame.location([high.x, 0], size: size))
        context.stroke(axes, with: .color(.white.opacity(0.22)), lineWidth: 1)
        context.draw(Text("\(Self.millimetres(step)) мм").font(.caption2).foregroundStyle(.white.opacity(0.35)), at: CGPoint(x: 36, y: size.height - 10))
    }

    private static func millimetres(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "ru_RU")).grouping(.never).precision(.fractionLength(0...3)))
    }

    private func path(ofElement index: Int, size: CGSize) -> Path {
        var path = Path()
        switch geometry.elements[index].kind {
        case .line:
            if let start = geometry.position(of: .init(index, 1)), let end = geometry.position(of: .init(index, 2)) {
                path.move(to: frame.location(start, size: size))
                path.addLine(to: frame.location(end, size: size))
            }
        case .circle:
            if let centre = geometry.position(of: .init(index, 3)), let radius = geometry.radius(of: index) {
                path.addEllipse(in: circle(centre, radius: radius, size: size))
            }
        case .arc:
            path.addLines(geometry.outline(ofArc: index).map { frame.location($0, size: size) })
        }
        return path
    }

    private func circle(_ centre: SIMD2<Double>, radius: Double, size: CGSize) -> CGRect {
        let at = frame.location(centre, size: size)
        let across = radius * frame.pixelsPerUnit
        return CGRect(x: at.x - across, y: at.y - across, width: 2 * across, height: 2 * across)
    }

    private func dot(_ point: SIMD2<Double>, big: Bool, color: Color, in context: inout GraphicsContext, size: CGSize) {
        let at = frame.location(point, size: size)
        let across = big ? 6.0 : 3.5
        let shape = Path(ellipseIn: CGRect(x: at.x - across, y: at.y - across, width: 2 * across, height: 2 * across))
        context.fill(shape, with: .color(color))
        context.stroke(shape, with: .color(.black.opacity(0.6)), lineWidth: 1)
    }

    /// The numbers of the dimensions, written beside what they size: a length by its line, a radius or a diameter by its circle or arc.
    private func drawNotes(in context: inout GraphicsContext, size: CGSize) {
        for constraint in constraints {
            guard let value = constraint.value, let first = constraint.first, geometry.elements.indices.contains(first.element) else { continue }
            let number = FeatureTreeModel.text(of: value)
            switch constraint.kind {
            case .distance where constraint.second == nil && first.point == 0:
                guard let start = geometry.position(of: .init(first.element, 1)), let end = geometry.position(of: .init(first.element, 2)) else { continue }
                let middle = frame.location((start + end) / 2, size: size)
                let along = end - start
                // Out to the side of the line by 12 points; the y of the canvas runs down.
                let normal = simd_length(along) > 0 ? SIMD2(-along.y, along.x) / simd_length(along) : SIMD2(0, 1)
                note(number, at: CGPoint(x: middle.x + normal.x * 12, y: middle.y - normal.y * 12), in: &context)
            case .radius, .diameter:
                guard let centre = geometry.position(of: .init(first.element, 3)), let radius = geometry.radius(of: first.element) else { continue }
                let at = frame.location(centre, size: size)
                // Out from the middle of an arc, or up and to the right of a circle.
                let angle = geometry.arc(first.element).map { $0.start + $0.sweep / 2 } ?? .pi / 4
                let out = radius * frame.pixelsPerUnit + 12
                note((constraint.kind == .radius ? "R " : "Ø ") + number, at: CGPoint(x: at.x + out * cos(angle), y: at.y - out * sin(angle)), in: &context)
            default:
                continue
            }
        }
    }

    private func note(_ text: String, at point: CGPoint, in context: inout GraphicsContext) {
        context.draw(Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Self.note), at: point)
    }

    /// What the next click would make, from the point already clicked to the pointer, and the point it would join.
    private func drawPreview(in context: inout GraphicsContext, size: CGSize) {
        guard tool != .select, let pointer else { return }
        if let target = joinTarget {
            let at = frame.location(target, size: size)
            context.stroke(Path(ellipseIn: CGRect(x: at.x - 8, y: at.y - 8, width: 16, height: 16)), with: .color(Self.picked), lineWidth: 1.5)
        }
        guard let anchor else { return }
        let from = frame.location(anchor.point, size: size), to = frame.location(pointer, size: size)
        var preview = Path()
        switch tool {
        case .line:
            preview.move(to: from)
            preview.addLine(to: to)
        case .rectangle:
            preview.addRect(CGRect(x: Swift.min(from.x, to.x), y: Swift.min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y)))
        case .circle:
            preview.addEllipse(in: circle(anchor.point, radius: simd_distance(anchor.point, pointer), size: size))
        case .arc:
            if let start = anchor.start {
                // The arc the next click would make, and where it would stop.
                preview.addLines(SketchGeometry.Arc(centre: anchor.point, from: start, to: pointer).outline().map { frame.location($0, size: size) })
            } else {
                preview.addEllipse(in: circle(anchor.point, radius: simd_distance(anchor.point, pointer), size: size))
            }
        case .select:
            break
        }
        context.stroke(preview, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
    }
}

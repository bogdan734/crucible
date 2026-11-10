import CrucibleCore
import SwiftUI
import simd

/// A sheet for drawing a sketch: drag points, click an edge to add one, ⌫ removes the selected one.
/// The result goes back as one command, so one undo takes it back.
struct ProfileEditor: View {
    let title: String
    let onDone: (ProfileEditorModel) -> Void
    let onCancel: () -> Void

    @State private var editor: ProfileEditorModel
    @State private var frame = SketchFrame(centre: .zero, pixelsPerUnit: 100)
    @State private var dragging: Int?
    @State private var dragStart: CGPoint?

    init(title: String, outline: [SIMD2<Double>], smooth: Bool, onDone: @escaping (ProfileEditorModel) -> Void, onCancel: @escaping () -> Void) {
        self.title = title
        self.onDone = onDone
        self.onCancel = onCancel
        _editor = State(initialValue: ProfileEditorModel(outline: outline, smooth: smooth))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            GeometryReader { proxy in
                Canvas { context, size in draw(in: &context, size: size) }
                    .contentShape(Rectangle())
                    .gesture(drag(in: proxy.size))
                    .onAppear { frame = SketchFrame.fitting(editor.outline, size: proxy.size) }
            }
            .frame(minWidth: 520, minHeight: 400)
            .background(Color(red: 0.07, green: 0.08, blue: 0.1), in: .rect(cornerRadius: 8))
            HStack(spacing: 16) {
                Toggle("Симметрия по оси", isOn: Binding(get: { editor.symmetric }, set: { editor.setSymmetric($0) }))
                Toggle("Сгладить", isOn: $editor.smooth)
                Text("\(ParameterPresenter.points(editor.outline.count)) · сетка \(gridLabel)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Отмена", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button("Готово") { onDone(editor) }.keyboardShortcut(.defaultAction)
            }
            Text("Тяните точки. Клик по ребру добавляет точку, ⌫ удаляет выбранную.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .onDeleteCommand { if let selected = editor.selected { editor.delete(selected) } }
    }

    private var gridLabel: String {
        let step = frame.gridStep
        return step >= 1 ? "\(Int(step)) м" : step >= 0.01 ? "\(Int((step * 100).rounded())) см" : "\(Int((step * 1000).rounded())) мм"
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = value.startLocation
                    dragging = handle(at: value.startLocation, size: size)
                    editor.selected = dragging
                }
                if let dragging { editor.move(dragging, to: frame.point(value.location, size: size)) }
            }
            .onEnded { value in
                let moved = hypot(value.location.x - value.startLocation.x, value.location.y - value.startLocation.y)
                if dragging == nil, moved < 3 {
                    let point = frame.point(value.location, size: size)
                    if let edge = editor.nearestEdge(to: point), edge.distance * frame.pixelsPerUnit < 10 {
                        editor.insert(after: edge.index, at: point)
                    } else {
                        editor.selected = nil
                    }
                }
                dragging = nil
                dragStart = nil
            }
    }

    private func handle(at location: CGPoint, size: CGSize) -> Int? {
        editor.points.indices.min { a, b in
            distance(frame.location(editor.points[a], size: size), location) < distance(frame.location(editor.points[b], size: size), location)
        }.flatMap { distance(frame.location(editor.points[$0], size: size), location) < 10 ? $0 : nil }
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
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
        context.stroke(axes, with: .color(.white.opacity(editor.symmetric ? 0.35 : 0.15)), lineWidth: 1)

        let curve = closedPath(editor.preview, size: size)
        context.fill(curve, with: .color(Color(red: 0.42, green: 0.62, blue: 0.9).opacity(0.28)))
        context.stroke(curve, with: .color(Color(red: 0.55, green: 0.72, blue: 0.98)), lineWidth: 2)
        context.stroke(closedPath(editor.outline, size: size), with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

        for (index, point) in editor.points.enumerated() {
            let centre = frame.location(point, size: size)
            let selected = index == editor.selected
            let dot = Path(ellipseIn: CGRect(x: centre.x - 5, y: centre.y - 5, width: 10, height: 10))
            context.fill(dot, with: .color(selected ? Color(red: 1, green: 0.72, blue: 0.28) : .white))
            context.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 1)
        }
    }

    private func closedPath(_ points: [SIMD2<Double>], size: CGSize) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: frame.location(first, size: size))
        for point in points.dropFirst() { path.addLine(to: frame.location(point, size: size)) }
        path.closeSubpath()
        return path
    }
}

/// A length on the sketch plane (metres in the profile editor, millimetres in the CAD sketch editor) ↔ points in the canvas, y up.
struct SketchFrame: Equatable {
    var centre: SIMD2<Double>
    var pixelsPerUnit: Double

    /// The outline centred with a margin.
    static func fitting(_ outline: [SIMD2<Double>], size: CGSize) -> SketchFrame {
        guard let first = outline.first else { return SketchFrame(centre: .zero, pixelsPerUnit: 100) }
        let low = outline.reduce(first) { simd_min($0, $1) }
        let high = outline.reduce(first) { simd_max($0, $1) }
        let span = simd_max(high - low, SIMD2(repeating: 1e-3))
        let scale = Swift.min(Double(size.width) / span.x, Double(size.height) / span.y) * 0.7
        return SketchFrame(centre: (low + high) / 2, pixelsPerUnit: scale)
    }

    func location(_ point: SIMD2<Double>, size: CGSize) -> CGPoint {
        CGPoint(
            x: (point.x - centre.x) * pixelsPerUnit + Double(size.width) / 2,
            y: Double(size.height) / 2 - (point.y - centre.y) * pixelsPerUnit)
    }

    func point(_ location: CGPoint, size: CGSize) -> SIMD2<Double> {
        SIMD2(
            (Double(location.x) - Double(size.width) / 2) / pixelsPerUnit + centre.x,
            (Double(size.height) / 2 - Double(location.y)) / pixelsPerUnit + centre.y)
    }

    /// 1, 2 or 5 times a power of ten, about 40 points apart.
    var gridStep: Double {
        let raw = 40 / pixelsPerUnit
        let power = pow(10, (log10(raw)).rounded(.down))
        return [1.0, 2, 5, 10].map { $0 * power }.first { $0 >= raw } ?? 10 * power
    }
}

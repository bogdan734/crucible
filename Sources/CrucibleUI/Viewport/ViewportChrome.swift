import CrucibleCore
import SwiftUI

/// The strip over the view that a CAD program puts there: show all, the isometric view, the standard views.
struct ViewToolbar: View {
    let navigator: ViewportNavigator

    var body: some View {
        HStack(spacing: 2) {
            button("Показать всё (⌘0)", "arrow.up.left.and.down.right.magnifyingglass") { navigator.fit() }
            button("Изометрия (⌘7)", "cube") { navigator.show(.isometric) }
            Divider().frame(height: 16)
            ForEach(Self.sides) { view in
                Button { navigator.show(view) } label: { StandardViewIcon(view: view) }
                    .buttonStyle(.borderless)
                    .frame(width: 26, height: 22)
                    .help("\(view.title) (⌘\(String(view.key)))")
                    .accessibilityLabel(view.title)
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(.thinMaterial, in: .capsule)
    }

    static let sides: [ViewportNavigator.StandardView] = [.front, .back, .left, .right, .top, .bottom]

    private func button(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: 26, height: 22)
            .help(title)
    }
}

/// A CAD program's little picture of a standard view: the cube seen from its corner with the side looked from filled in, through
/// the cube when it is one of the far ones.
struct StandardViewIcon: View {
    let view: ViewportNavigator.StandardView

    var body: some View {
        Canvas { context, size in
            let scale = size.width / 1.75
            func place(_ p: SIMD2<Float>) -> CGPoint {
                CGPoint(x: size.width / 2 + CGFloat(p.x) * scale, y: size.height / 2 - CGFloat(p.y) * scale)
            }
            let sides = ViewCubeGeometry.sides(for: Self.corner)
            func path(_ face: ViewCubeGeometry.Face) -> Path {
                var path = Path()
                path.addLines(face.corners.map(place))
                path.closeSubpath()
                return path
            }
            for face in sides where face.view == view { context.fill(path(face), with: .color(.accentColor)) }
            for face in sides {
                context.stroke(path(face), with: .color(.primary.opacity(face.facing > 0 ? 0.8 : 0.3)), lineWidth: 0.8)
            }
        }
        .frame(width: 17, height: 17)
    }

    private static let corner: OrbitCamera = {
        var camera = OrbitCamera.initial
        (camera.yaw, camera.pitch) = ViewportNavigator.StandardView.isometric.angles
        return camera
    }()
}

/// The line under the view a CAD program keeps: what is selected, how the pointer moves the view, and the units.
struct ViewportStatusBar: View {
    let selection: String
    let navigator: ViewportNavigator
    @AppStorage(MiddleButtonStyle.key) private var middle = MiddleButtonStyle.pans

    var body: some View {
        HStack(spacing: 12) {
            Text(selection).lineLimit(1)
            Spacer(minLength: 8)
            Text(Self.hint(middle)).lineLimit(1).foregroundStyle(.secondary).help("Двойной щелчок средней кнопкой — показать всё")
            Spacer(minLength: 8)
            Text(Self.distance(navigator.camera.distance)).foregroundStyle(.secondary).monospacedDigit()
            Text("СИ: м, кг, с").foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// How the pointer moves the view, in the words of the bar.
    static func hint(_ style: MiddleButtonStyle) -> String {
        switch style {
        case .pans: "ЛКМ, ⇧СКМ — вращать · СКМ, ПКМ — сдвиг · колесо — масштаб"
        case .turns: "ЛКМ, СКМ — вращать · ⌃СКМ, ПКМ — сдвиг · колесо — масштаб"
        }
    }

    /// How far off the eye is, in the words of the bar.
    static func distance(_ metres: Float) -> String {
        "Камера: " + Double(metres).formatted(.number.precision(.significantDigits(1...3)).locale(Locale(identifier: "ru_RU"))) + " м"
    }

    /// What is selected, by name and kind.
    static func selection(_ id: ComponentID?, in graph: ModelGraph, registry: ComponentRegistry) -> String {
        guard let id, let component = graph.components[id] else { return "Ничего не выбрано" }
        let kind = registry.spec(component.kind)?.names[.ru] ?? component.kind
        return "Выбрано: \(component.name) — \(kind)"
    }
}

/// The «Виды» menu: show all and the standard views of the window in front, on the keys CAD programs give them.
public struct ViewCommands: Commands {
    @FocusedValue(\.viewportNavigator) private var navigator
    @AppStorage(MiddleButtonStyle.key) private var middle = MiddleButtonStyle.pans

    public init() {}

    public var body: some Commands {
        CommandMenu("Виды") {
            Button("Показать всё") { navigator?.fit() }
                .keyboardShortcut("0")
                .disabled(navigator == nil)
            Divider()
            ForEach(ViewportNavigator.StandardView.allCases) { view in
                Button(view.title) { navigator?.show(view) }
                    .keyboardShortcut(KeyEquivalent(view.key))
                    .disabled(navigator == nil)
            }
            Divider()
            Picker("Средняя кнопка мыши", selection: $middle) {
                ForEach(MiddleButtonStyle.allCases) { Text($0.title).tag($0) }
            }
        }
    }
}

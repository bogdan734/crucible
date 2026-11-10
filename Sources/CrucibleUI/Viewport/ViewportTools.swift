import CrucibleCore
import CrucibleGeometry
import Observation
import SwiftUI

/// What the person has switched on over the 3D view: the section that cuts the model open, the ruler, and the view that pulls a
/// group apart.
@MainActor @Observable
final class ViewportTools {
    var section: ViewportSection?
    /// Nil while the ruler is off; with no point in it, it waits for the first click.
    private(set) var ruler: Ruler?
    /// Nil while the model is shown as it stands.
    var explosion: Explosion?
    /// The axis the section used last, so that switching it off and on again comes back to it.
    private(set) var lastAxis = ViewportSection.Axis.z

    /// A length as the numbers over the view write it: millimetres to four digits, without the unit.
    static func millimetres(_ metres: Double) -> String {
        UnitFormatter(lang: .ru).value(Quantity(si: metres, dimension: CrucibleCore.Dimension.length), in: "mm", digits: 4)
    }

    /// From one side of the model to the other along an axis, in world metres; nil when nothing is drawn.
    static func range(of axis: ViewportSection.Axis, in bounds: AABB?) -> ClosedRange<Double>? {
        guard let bounds, !bounds.isEmpty else { return nil }
        return bounds.min[axis.rawValue]...bounds.max[axis.rawValue]
    }

    /// Cuts the model open across its middle, or puts it back.
    func toggleSection(over bounds: AABB?) {
        if section != nil {
            section = nil
        } else {
            section = Self.plane(on: lastAxis, over: bounds)
        }
    }

    /// Moves the plane to another axis, across the middle of the model.
    func use(_ axis: ViewportSection.Axis, over bounds: AABB?) {
        guard section != nil, let plane = Self.plane(on: axis, over: bounds) else { return }
        lastAxis = axis
        section = plane
    }

    /// Takes the other side of the plane away.
    func flip() { section?.flipped.toggle() }

    func toggleRuler() { ruler = ruler == nil ? Ruler() : nil }

    /// A click on the model while the ruler is on: its first point, its second, or the first of a new measurement.
    func place(_ point: SIMD3<Float>) { ruler?.place(point) }

    /// Forgets the points but leaves the ruler on.
    func restartRuler() {
        if ruler != nil { ruler = Ruler() }
    }

    /// Pulls `group` apart, or puts it back; with no group to take, a view that is off stays off.
    func toggleExplosion(of group: ComponentID?) {
        explosion = explosion == nil ? group.map { Explosion(group: $0) } : nil
    }

    /// The group the switch takes: the selected one, or the nearest above the selected part, as long as it has two parts or more.
    static func group(for selection: ComponentID?, in graph: ModelGraph, registry: ComponentRegistry) -> ComponentID? {
        var current = selection
        while let id = current {
            if !Explosion.parts(of: id, in: graph, registry: registry).isEmpty { return id }
            current = graph.components[id]?.parent
        }
        return nil
    }

    /// Across the middle of the model. The view starts at +x, −y and above, so the side that goes is the one it faces, and the cut
    /// face shows at once.
    private static func plane(on axis: ViewportSection.Axis, over bounds: AABB?) -> ViewportSection? {
        guard let range = range(of: axis, in: bounds) else { return nil }
        return ViewportSection(axis: axis, offset: (range.lowerBound + range.upperBound) / 2, flipped: axis == .y)
    }
}

/// The section over the 3D view: a switch, and once it is on the axis, where the plane stands and which side goes.
struct SectionControl: View {
    @Bindable var tools: ViewportTools
    /// The box round everything drawn; nil when nothing is.
    let bounds: AABB?

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { tools.section != nil }, set: { _ in tools.toggleSection(over: bounds) })) {
                Label("Разрез", systemImage: "square.split.2x1")
            }
            .toggleStyle(.button)
            .disabled(ViewportTools.range(of: .x, in: bounds) == nil)
            .help("Разрезать модель плоскостью: срез виден штриховкой")
            if let section = tools.section, let range = ViewportTools.range(of: section.axis, in: bounds) {
                Picker("Ось разреза", selection: Binding(get: { section.axis }, set: { tools.use($0, over: bounds) })) {
                    ForEach(ViewportSection.Axis.allCases, id: \.self) { Text($0.letter).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                if range.lowerBound < range.upperBound {
                    Slider(value: Binding(get: { section.offset }, set: { tools.section?.offset = $0 }), in: range)
                        .frame(width: 180)
                }
                Text(Self.millimetres(section.offset))
                    .font(.caption.monospacedDigit())
                    .frame(width: 72, alignment: .trailing)
                Button("Убрать другую сторону", systemImage: "arrow.left.arrow.right") { tools.flip() }
                    .labelStyle(.iconOnly)
                    .help("Убрать другую сторону плоскости")
            }
        }
        .controlSize(.small)
        .padding(8)
        .background(.thinMaterial, in: .rect(cornerRadius: 10))
    }

    static func millimetres(_ metres: Double) -> String { ViewportTools.millimetres(metres) + " мм" }
}

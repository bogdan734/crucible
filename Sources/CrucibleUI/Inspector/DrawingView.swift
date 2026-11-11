import AppKit
import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import SwiftUI
import UniformTypeIdentifiers

/// The drawing of a CAD part, or of an assembly: the sides to draw, the section if one is wanted, the sheet as a picture, and a menu
/// that writes it as PDF, SVG or DXF.
struct DrawingView: View {
    let model: DrawingModel
    let part: ComponentID

    @State private var saveError: String?

    private static let assemblyHint = "Проекция сборки: детали на своих местах, список деталей, номера деталей на изометрии, размеры, рамка и основная надпись"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sides
            section
            explosion
            HStack {
                Button("Начертить", systemImage: "pencil.and.ruler") { Task { await model.run(part) } }
                    .disabled(!model.canRun || model.busy != nil)
                    .help(model.canRun ? (model.isAssembly(part) ? Self.assemblyHint : "Проекция точного тела детали, размеры, рамка и основная надпись") : CADMessage.noEngine)
                if model.busy == part { ProgressView().controlSize(.small) }
            }
            outcome
        }
        .padding(.vertical, 2)
    }

    private var sides: some View {
        let drawn = model.sides(of: part)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(CADDrawing.Side.allCases, id: \.self) { side in
                Toggle(
                    DrawingModel.title(of: side),
                    isOn: Binding(get: { drawn.contains(side) }, set: { _ in model.toggle(side, of: part) })
                )
                .toggleStyle(.checkbox)
            }
        }
    }

    /// The side that is cut across and where: left empty, the plane goes halfway through the part.
    private var section: some View {
        let cut = model.section(of: part)
        return HStack {
            Text("Разрез:")
            Picker("Разрез", selection: Binding(get: { cut?.side }, set: { model.setSection($0, of: part) })) {
                Text("Нет").tag(CADDrawing.Side?.none)
                ForEach(CADDrawing.Side.allCases.filter { $0 != .iso }, id: \.self) { side in
                    Text(DrawingModel.title(of: side)).tag(CADDrawing.Side?.some(side))
                }
            }
            .labelsHidden().fixedSize()
            .help("\(model.isAssembly(part) ? "Сборка" : "Деталь") режется плоскостью поперёк взгляда этого вида, половина перед плоскостью убирается, вид штрихуется")
            if cut != nil {
                TextField("посередине", value: Binding(get: { cut?.at }, set: { model.setSectionPlace($0, of: part) }), format: .number)
                    .frame(width: 90)
                    .help(
                        model.isAssembly(part)
                            ? "Где плоскость, мм вдоль оси, на которую смотрит вид, в осях группы; пусто — посередине сборки"
                            : "Где плоскость, мм вдоль оси, на которую смотрит вид, в осях детали; пусто — посередине детали")
                Text("мм").foregroundStyle(.secondary)
            }
        }
    }

    /// For an assembly: the axis its parts are pulled apart along in the isometric view, and how far.
    @ViewBuilder private var explosion: some View {
        if model.isAssembly(part) {
            let pulled = model.explosion(of: part)
            HStack {
                Text("Взрыв-схема:")
                Picker("Взрыв-схема", selection: Binding(get: { pulled?.axis }, set: { model.setExplosion($0, of: part) })) {
                    Text("Нет").tag(WorldAxis?.none)
                    ForEach(WorldAxis.allCases, id: \.self) { axis in Text(axis.letter).tag(WorldAxis?.some(axis)) }
                }
                .labelsHidden().fixedSize()
                .help("Изометрия сборки рисуется с деталями, разнесёнными вдоль этой оси от середины, и линиями разноса; остальные виды — как есть")
                if let pulled {
                    TextField("1", value: Binding(get: { pulled.factor }, set: { model.setExplosionFactor($0, of: part) }), format: .number)
                        .frame(width: 60)
                        .help("Во сколько раз дальше от середины сборки уходит каждая деталь: 1 — вдвое дальше, чем она стояла")
                }
            }
        }
    }

    @ViewBuilder private var outcome: some View {
        switch model.outcome(of: part) {
        case .drawn(let sheet)?:
            if let picture = model.picture(of: part) {
                Image(decorative: picture, scale: 1)
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .overlay(Rectangle().strokeBorder(.separator))
                    .accessibilityLabel("Чертёж, масштаб \(sheet.scale.label)")
            }
            Text("Масштаб \(sheet.scale.label). Размеры, мм: \(sheet.dimensions.joined(separator: ", "))")
                .font(.caption).foregroundStyle(.secondary)
            if !sheet.unnumbered.isEmpty {
                Text("Позиции без шарика: \(sheet.unnumbered.map(String.init).joined(separator: ", ")). Ни один вид их не показывает: проведите разрез через них.")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Menu("Сохранить", systemImage: "square.and.arrow.up") {
                    ForEach(CADSheet.Format.allCases, id: \.self) { format in
                        Button("\(format.rawValue.uppercased())…") { save(format) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Лист в PDF, SVG или DXF; DXF открывают все CAD-программы и станки с ЧПУ")
            }
            if let saveError { Text(saveError).font(.caption).foregroundStyle(.red) }
        case .refused(let message)?:
            Text(message).font(.caption).foregroundStyle(.red)
        case nil:
            EmptyView()
        }
    }

    private func save(_ format: CADSheet.Format) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = UTType(filenameExtension: format.rawValue).map { [$0] } ?? []
        panel.nameFieldStringValue = model.fileName(of: part, as: format)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveError = model.save(part, as: format, to: url)
    }
}
